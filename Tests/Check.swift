import AppKit

@main
struct Check {
    static func bitmap(_ width: Int, _ height: Int) -> CGContext {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    }

    static func rgba(_ image: CGImage, _ x: Int, _ y: Int) -> Int {
        let sample = bitmap(1, 1)
        sample.draw(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1))!,
                    in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let pixel = sample.data!.assumingMemoryBound(to: UInt8.self)
        return Int(pixel[0]) << 24 | Int(pixel[1]) << 16 | Int(pixel[2]) << 8 | Int(pixel[3])
    }

    static func rgb(_ image: CGImage, _ x: Int, _ y: Int) -> Int {
        rgba(image, x, y) >> 8
    }

    @MainActor
    static func main() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: folder) }

        // Red top left, clear top right, blue bottom half.
        let source = bitmap(80, 40)
        source.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        source.fill(CGRect(x: 0, y: 20, width: 40, height: 20))
        source.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        source.fill(CGRect(x: 0, y: 0, width: 80, height: 20))
        let png = NSBitmapImageRep(cgImage: source.makeImage()!).representation(using: .png, properties: [:])!
        for name in ["1.png", "2.png"] { try png.write(to: folder.appendingPathComponent(name)) }
        let manifest = """
        [{"file":"1.png","name":"Star","x":100,"y":100,"width":80,"height":40,"visible":true},
         {"file":"2.png","name":"Moon","x":0,"y":0,"width":80,"height":40,"visible":false}]
        """
        try Data(("\u{feff}" + manifest).utf8).write(to: folder.appendingPathComponent("Sheet.json"))
        let library = try Library(folder: folder)
        let layout = try library.load()
        precondition(library.artwork.map(\.name) == ["Moon", "Star"])
        precondition(layout.count == 1 && layout[0].file == "1.png")
        let image = library.image("1.png")!
        var sticker = layout[0]
        precondition(sticker.contains(CGPoint(x: 110, y: 110), in: image))
        precondition(!sticker.contains(CGPoint(x: 170, y: 110), in: image))
        sticker.angle = 90
        sticker.resize(by: 2)
        precondition(sticker.center == CGPoint(x: 140, y: 120))
        precondition(sticker.contains(CGPoint(x: 160, y: 80), in: image))
        precondition(!sticker.contains(CGPoint(x: 160, y: 160), in: image))
        try library.save([sticker])
        let restored = try Library(folder: folder).load()
        precondition(restored == [sticker])
        let rendered = try library.render(restored)
        precondition(rendered.width == 2550 && rendered.height == 3300)
        precondition(rendered.colorSpace?.name == CGColorSpace.sRGB)
        precondition(rgb(rendered, 160, 80) == 0xff0000)
        precondition(rgb(rendered, 160, 160) == 0xffffff)
        precondition(rgb(rendered, 120, 160) == 0x0000ff)
        precondition(pixelsPerInch == 318.75)
        try checkPDF(image, rendered: rendered)
        try checkNewArtwork(folder)
        try checkUnstyledLayer(folder, png)
        try checkPhotoshopStroke(folder)
        try checkFixedBorders(folder)
        try checkPacking(image)
        try checkCatalog(folder, png)
        try checkLayoutValidation(folder, png)
        try checkRenameUndo(folder, png)
        try checkStarter(folder)
        try checkAdjustableBorders(folder)
        try checkCategories(folder)
        try checkEditor(folder)
        print("Library, categories, favorites, undo, borders, packing, print and PDF checks passed.")
    }

    @MainActor
    static func checkLayoutValidation(_ folder: URL, _ png: Data) throws {
        let root = folder.appendingPathComponent("Layouts")
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        let sample = root.appendingPathComponent("Sample.png")
        try png.write(to: sample)
        try png.write(to: root.appendingPathComponent("Working.png"))
        let manifest = """
        [{"file":"Sample.png","name":"Sample","x":-5,"y":2,"width":200,"height":140,"addOutline":true,"visible":true}]
        """
        try Data(manifest.utf8).write(to: root.appendingPathComponent("Sheet.json"))
        let lib = try Library(folder: root)
        let original = try lib.loadOriginal()
        precondition(original[0].x == -5) // Photoshop layers may cross the page edge.
        let sticker = lib.catalog.first { $0.file == "Working.png" }!.centered()
        try lib.save([sticker])
        try fm.removeItem(at: sample)
        // A cached image must not let Restore overwrite a usable working sheet.
        precondition((try? lib.loadOriginal()) == nil)
        let reopened = try Library(folder: root)
        precondition((try? reopened.loadOriginal()) == nil)
        let saved = try reopened.load()
        precondition(saved == [sticker])

        // Resizing very narrow artwork to three inches can leave a subpixel short side.
        let thin = Artwork(file: sticker.file, name: "Line", width: 1, height: 2000, addOutline: true).centered()
        try lib.save([thin])
        let line = try lib.load()
        precondition(line == [thin] && thin.artworkWidth < 1)

        var wide = sticker, distant = sticker, empty = sticker, invalidRotation = sticker
        wide.width = 1e25
        distant.y = -1e25
        empty.height = sticker.outlineSpan
        invalidRotation.angle = 1e308
        for invalid in [[wide], [distant], [empty], [invalidRotation], [sticker, sticker]] {
            try lib.save(invalid)
            precondition((try? lib.load()) == nil)
        }
        let badManifest = manifest.replacingOccurrences(of: "200", with: "0")
        try Data(badManifest.utf8).write(to: root.appendingPathComponent("Sheet.json"))
        precondition((try? Library(folder: root)) == nil)
    }

    @MainActor
    static func checkRenameUndo(_ folder: URL, _ png: Data) throws {
        let root = folder.appendingPathComponent("Duplicate names")
        for category in ["Cats", "Dogs"] {
            let group = root.appendingPathComponent(category)
            try FileManager.default.createDirectory(at: group, withIntermediateDirectories: true)
            try png.write(to: group.appendingPathComponent("Sticker.png"))
        }
        let lib = try Library(folder: root)
        let art = lib.catalog[0]
        let renamed = try lib.rename(art, to: "New", placements: [art.centered()])
        let undone = try renamed.library.rename(renamed.renamed, to: art.name,
                                                placements: renamed.placements, restoring: art)
        precondition(undone.renamed.file == art.file && undone.placements[0].file == art.file)
        precondition(undone.library.catalog.count == 2)

        // Undo can restore matching labels, never overwrite a file at the same path.
        try png.write(to: root.appendingPathComponent(renamed.renamed.file))
        let occupied = try Library(folder: root)
        let redo = try? occupied.rename(art, to: "New", placements: undone.placements, restoring: renamed.renamed)
        precondition(redo == nil)
    }

    @MainActor
    static func checkStarter(_ folder: URL) throws {
        let source = URL(fileURLWithPath: "Starter", isDirectory: true)
        let destination = folder.appendingPathComponent("Peel Monster/Library")
        try Library.installStarter(from: source, at: destination)
        let lib = try Library(folder: destination)
        let items = try lib.load()
        precondition(lib.categories == ["Samples"] && lib.catalog.count == 7)
        precondition(items.count == 7 && items.allSatisfy { $0.addOutline })
        precondition(lib.catalog.allSatisfy { max($0.width, $0.height) == 1536 })
        let images = Dictionary(uniqueKeysWithValues: items.map { ($0.id.uuidString, lib.sticker($0)!) })
        precondition(cutConflicts(items, images: images, gap: cutGap).isEmpty)
        let packed = try packSheet(items, images: images, fillWith: nil)
        precondition(packed.count == items.count)
        precondition(cutConflicts(packed, images: images, gap: cutGap).isEmpty)

        // The three-inch example in the README uses a new copy from the library.
        let ufo = lib.catalog.first { $0.name == "Cosmic Pickup" }!.centered()
        let shape = lib.sticker(ufo)!
        let copies = try packSheet([ufo], images: [ufo.id.uuidString: shape], fillWith: ufo.id)
        precondition(abs(ufo.height / pixelsPerInch - 3) < 0.0001)
        precondition(Int(sheet.width / ufo.width) * Int(sheet.height / ufo.height) == 6)
        precondition(copies.count >= 8 && copies.allSatisfy { $0.rect == ufo.rect })
        let masks = Dictionary(uniqueKeysWithValues: copies.map { ($0.id.uuidString, shape) })
        precondition(cutConflicts(copies, images: masks, gap: cutGap).isEmpty)

        // On relaunch, keep edits and leave the original starter assets untouched.
        let result = try lib.rename(lib.catalog[0], to: "My first sticker", placements: items)
        try result.library.save([])
        try Library.installStarter(from: source, at: destination)
        let reopened = try Library(folder: destination)
        let saved = try reopened.load()
        precondition(saved.isEmpty && reopened.initial.contains { $0.file == result.renamed.file })
        precondition(FileManager.default.fileExists(atPath: source.appendingPathComponent(lib.catalog[0].file).path))
    }

    @MainActor
    static func checkPhotoshopStroke(_ folder: URL) throws {
        let dir = folder.appendingPathComponent("Baked")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        let source = bitmap(200, 160)
        source.setFillColor(gray: 0, alpha: 1)
        source.fill(CGRect(x: 0, y: 0, width: 200, height: 160))
        source.setFillColor(gray: 1, alpha: 1)
        source.fill(CGRect(x: 3, y: 3, width: 194, height: 154))
        source.setFillColor(gray: 0, alpha: 1)
        source.fill(CGRect(x: 44, y: 44, width: 112, height: 72))
        source.clear(CGRect(x: 0, y: 120, width: 40, height: 40))
        source.clear(CGRect(x: 90, y: 20, width: 20, height: 12))
        let png = NSBitmapImageRep(cgImage: source.makeImage()!).representation(using: .png, properties: [:])!
        try png.write(to: dir.appendingPathComponent("Print.png"))
        let manifest = """
        [{"file":"Print.png","name":"Print","x":0,"y":0,"width":200,"height":160,"visible":true}]
        """
        try Data(manifest.utf8).write(to: dir.appendingPathComponent("Sheet.json"))
        let library = try Library(folder: dir)
        for factor: CGFloat in [0.5, 2, 1, 0.5] {
            var item = library.initial[0]
            item.resize(by: factor)
            item.angle = 90
            item.center = CGPoint(x: 300, y: 300)
            let rendered = try library.render([item])
            let left = Int(item.bounds.minX.rounded()), top = Int(item.bounds.minY.rounded())
            // Fractional placements may snap by one pixel. Require exactly three
            // solid black pixels, with no gray resampling on either edge.
            for line in [(-2...9).map { rgb(rendered, left + $0, 300) },
                         (-2...9).map { rgb(rendered, 300, top + $0) }] {
                let start = line.firstIndex(of: 0)!
                precondition((1...3).contains(start))
                for i in line.indices {
                    precondition(line[i] == ((start..<start + 3).contains(i) ? 0 : 0xffffff))
                }
            }
            precondition(rgb(rendered, 300, 300) == 0)
            let cut = library.sticker(item)!
            precondition(rgba(cut, 0, 0) == 0)
            // No cutter line around a hole in the middle of the white border.
            precondition(rgb(rendered, left + 33, 300) == 0xffffff)
        }
    }

    @MainActor
    static func checkFixedBorders(_ folder: URL) throws {
        let dir = folder.appendingPathComponent("Borders")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        let image = bitmap(692, 452)
        image.setFillColor(gray: 0, alpha: 1)
        image.fill(CGRect(x: 0, y: 0, width: 692, height: 452))
        image.setFillColor(gray: 1, alpha: 1)
        image.fill(CGRect(x: 3, y: 3, width: 686, height: 446))
        image.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        image.fill(CGRect(x: 46, y: 46, width: 600, height: 360))
        image.setFillColor(gray: 1, alpha: 1)
        image.fill(CGRect(x: 316, y: 196, width: 60, height: 60))
        let png = NSBitmapImageRep(cgImage: image.makeImage()!).representation(using: .png, properties: [:])!
        try png.write(to: dir.appendingPathComponent("Card.png"))
        let layer = """
        [{"file":"Card.png","name":"Card","x":100,"y":100,"width":692,"height":452,"visible":true}]
        """
        try Data(layer.utf8).write(to: dir.appendingPathComponent("Sheet.json"))
        let lib = try Library(folder: dir)
        let old = Placement(file: "Card.png", x: 400, y: 400, width: 346, height: 226, angle: 90)
        try lib.save([old])
        let saved = try lib.load()[0]
        precondition(saved.center == old.center && saved.angle == old.angle && saved.width == old.width)
        for var item in [saved, lib.initial[0], lib.catalog[0].centered()] {
            for inches in [2.0, 4.0, 3.0, 2.0] {
                item.setInches(inches, horizontal: item.angle == 0)
                let sticker = lib.sticker(item)!
                for i in 0...43 {
                    let expected = i < 3 ? 0x000000ff : (i < 43 ? 0xffffffff : 0xff0000ff)
                    precondition(rgba(sticker, i, sticker.height / 2) == expected, "side border at \(inches) inches")
                    precondition(rgba(sticker, sticker.width / 2, i) == expected, "top border at \(inches) inches")
                    precondition(rgba(sticker, sticker.width - 1 - i, sticker.height / 2) == expected)
                    precondition(rgba(sticker, sticker.width / 2, sticker.height - 1 - i) == expected)
                }
                precondition(rgba(sticker, sticker.width / 2, sticker.height / 2) == 0xffffffff)
                precondition(abs(item.artworkWidth / item.artworkHeight - 600.0 / 360) < 0.0001)
                precondition(abs(item.width / pixelsPerInch - inches) < 0.0001)
            }
        }
        try lib.save([saved])
        let reloaded = try lib.load()
        precondition(reloaded == [saved])
    }

    @MainActor
    static func checkUnstyledLayer(_ folder: URL, _ png: Data) throws {
        let dir = folder.appendingPathComponent("Unstyled")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent(".Layouts"), withIntermediateDirectories: true)
        for file in ["Art.png", ".Layouts/Copy.png"] { try png.write(to: dir.appendingPathComponent(file)) }
        let manifest = """
        [{"file":"Art.png","name":"Art","x":0,"y":0,"width":80,"height":40,"visible":false,"angle":180,"addOutline":true},
         {"file":".Layouts/Copy.png","name":"Art","x":0,"y":0,"width":80,"height":40,"visible":true}]
        """
        try Data(manifest.utf8).write(to: dir.appendingPathComponent("Sheet.json"))
        let lib = try Library(folder: dir)
        let art = lib.catalog[0]
        precondition(art.centered().addOutline && art.centered().angle == 180)
        precondition(!lib.initial[0].addOutline)
        let old = Placement(file: art.file, x: 100, y: 100, width: 886, height: 486)
        try lib.save([old])
        let saved = try lib.load()
        precondition(saved[0].addOutline && saved[0].bounds == old.bounds)
        let renamed = try lib.rename(art, to: "New", placements: saved)
        let copy = renamed.library.artwork.first { $0.category == ".Layouts" }!
        precondition(renamed.library.catalogEntry(for: copy)?.file == "New.png")
        precondition(renamed.renamed.addOutline && renamed.renamed.angle == 180)
        for item in [renamed.placements[0], renamed.renamed.centered()] {
            let cut = renamed.library.sticker(item)!
            let x = cut.width / 4
            precondition(rgba(cut, x, 2) == 0x000000ff && rgba(cut, x, 3) == 0xffffffff)
            precondition(rgba(cut, x, 42) == 0xffffffff && rgba(cut, x, 43) == 0xff0000ff)
        }
    }

    @MainActor
    static func checkCatalog(_ folder: URL, _ png: Data) throws {
        let dir = folder.appendingPathComponent("Catalog")
        for group in ["Planets", ".Layouts"] {
            let subfolder = dir.appendingPathComponent(group)
            try FileManager.default.createDirectory(at: subfolder, withIntermediateDirectories: true)
            try png.write(to: subfolder.appendingPathComponent("Star.png"))
        }
        let manifest = """
        [{"file":"Planets/Star.png","name":"Star","x":0,"y":0,"width":80,"height":40,"visible":false,"angle":90},
         {"file":".Layouts/Star.png","name":"Star","x":20,"y":30,"width":80,"height":40,"visible":true},
         {"file":"Planets/Star.png","name":"Star","x":120,"y":30,"width":40,"height":20,"visible":true}]
        """
        try Data(manifest.utf8).write(to: dir.appendingPathComponent("Sheet.json"))
        try png.write(to: dir.appendingPathComponent("Planets/Zebra.png"))
        let lib = try Library(folder: dir)
        let layout = try lib.load()
        precondition(layout.count == 2 && layout[0].file == ".Layouts/Star.png" && layout[0].angle == 0)
        precondition(lib.catalog.allSatisfy { $0.category == "Planets" })
        precondition(lib.catalog.map(\.name) == ["Star", "Zebra"])
        precondition(lib.sortedCatalog(.nameDescending).map(\.name) == ["Zebra", "Star"])
        let newest = lib.sortedCatalog(.newest), oldest = lib.sortedCatalog(.oldest)
        precondition(newest[0].added >= newest[1].added && oldest[0].added <= oldest[1].added)
        let placed = lib.catalog[0].centered()
        precondition(!placed.addOutline && placed.angle == 90 && abs(placed.bounds.height / pixelsPerInch - 3) < 0.0001)

        var expected = layout + [placed, lib.catalog[1].centered()]
        try lib.save(expected)
        for invalid in ["  ", "../Outside", "Zebra"] {
            let rejected = try? lib.rename(lib.catalog[0], to: invalid, placements: expected)
            precondition(rejected == nil)
        }
        let unchanged = try Library(folder: dir).load()
        precondition(unchanged == expected)

        let raw = try lib.rename(lib.catalog[1], to: "  Apple  ", placements: expected)
        expected[3].file = "Planets/Apple.png"
        precondition(raw.placements == expected && raw.library.catalog.map(\.name) == ["Apple", "Star"])
        precondition(raw.library.catalog[0].addOutline)

        // Only filenames change on the working sheet, including every copy of Star.
        let renamed = try raw.library.rename(raw.library.catalog[1], to: "Moon", placements: expected)
        expected[1].file = "Planets/Moon.png"
        expected[2].file = "Planets/Moon.png"
        let reopened = try Library(folder: dir)
        let saved = try reopened.load()
        precondition(renamed.placements == expected && saved == expected)
        precondition(reopened.catalog.map(\.name) == ["Apple", "Moon"])
        precondition(!reopened.catalog[1].addOutline && reopened.catalog[1].angle == 90)
        precondition(reopened.initial.map(\.file) == [".Layouts/Star.png", "Planets/Moon.png"])
        precondition(reopened.artwork.first { $0.file == ".Layouts/Star.png" }?.name == "Moon")

        // Force the last write to fail. The old PNG and manifest must still agree.
        let working = dir.appendingPathComponent("Working Sheet.stickers")
        try FileManager.default.removeItem(at: working)
        try FileManager.default.createDirectory(at: working, withIntermediateDirectories: false)
        let failed = try? reopened.rename(reopened.catalog[1], to: "Comet", placements: saved)
        precondition(failed == nil)
        let restored = try Library(folder: dir)
        precondition(restored.catalog.map(\.name) == ["Apple", "Moon"])
        precondition(restored.initial.map(\.file) == reopened.initial.map(\.file))
    }

    static func checkPacking(_ image: CGImage) throws {
        // The second sticker sits inside the first one's clear top-right corner.
        let a = Placement(file: "1.png", x: 100, y: 100, width: 80, height: 40)
        var b = Placement(file: "1.png", x: 148, y: 72, width: 80, height: 40)
        let masks = [a.id.uuidString: image, b.id.uuidString: image]
        precondition(cutConflicts([a, b], images: masks, gap: 8).isEmpty)
        b.x -= 1
        precondition(cutConflicts([a, b], images: masks, gap: 8) == [a.id, b.id])

        // Only two solid rectangles fit, and both have to turn sideways.
        let solid = image.cropping(to: CGRect(x: 0, y: 0, width: 20, height: 20))!
        let originals = (0..<3).map { _ in Placement(file: "solid.png", x: 0, y: 0, width: 1600, height: 2300) }
        func images(_ items: [Placement]) -> [String: CGImage] {
            Dictionary(uniqueKeysWithValues: items.map { ($0.id.uuidString, solid) })
        }
        let packed = try packSheet(originals, images: images(originals))
        let seed = originals[0]
        let filled = try packSheet([seed], images: images([seed]), fillWith: seed.id)
        precondition(Set(packed.map(\.id)).isSubset(of: Set(originals.map(\.id))))
        precondition(filled.contains { $0.id == seed.id })
        for result in [packed, filled] {
            precondition(result.count == 2 && result[0].id != result[1].id)
            precondition(result.allSatisfy { $0.file == seed.file && $0.rect == seed.rect && $0.bounds.width > $0.bounds.height })
            precondition(cutConflicts(result, images: images(result), gap: cutGap).isEmpty)
        }
    }

    @MainActor
    static func checkNewArtwork(_ folder: URL) throws {
        let art = bitmap(100, 80)
        precondition(trimTransparentEdges(art.makeImage()!) == nil)
        // Faint export residue must not enlarge the measured artwork or count as a sticker.
        art.setFillColor(red: 0, green: 0, blue: 0, alpha: 1.0 / 255)
        art.fill(CGRect(x: 0, y: 0, width: 100, height: 80))
        precondition(trimTransparentEdges(art.makeImage()!) == nil)
        art.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        art.fill(CGRect(x: 4, y: 7, width: 80, height: 40))
        let png = NSBitmapImageRep(cgImage: art.makeImage()!).representation(using: .png, properties: [:])!
        try png.write(to: folder.appendingPathComponent("fresh.png"))
        let library = try Library(folder: folder)
        let fresh = library.artwork.first { $0.file == "fresh.png" }!
        precondition(fresh.addOutline && fresh.width == 80 && fresh.height == 40)
        var item = fresh.centered()
        precondition(abs(item.bounds.width / pixelsPerInch - 3) < 0.0001)
        item.angle = 90
        item.setInches(2.4, horizontal: true)
        precondition(abs(item.bounds.width / pixelsPerInch - 2.4) < 0.0001)
        precondition(abs(item.artworkWidth / item.artworkHeight - 2) < 0.0001)
        let cut = library.sticker(item)!
        precondition(cut.height == 765 && cut.width == 1444)
        precondition(rgba(cut, 0, 0) == 0 && rgba(cut, cut.width - 1, cut.height - 1) == 0)
        for x in 0...43 {
            let expected = x < 3 ? 0x000000ff : (x < 43 ? 0xffffffff : 0xff0000ff)
            precondition(rgba(cut, x, cut.height / 2) == expected)
            precondition(rgba(cut, cut.width / 2, x) == expected)
        }
    }

    @MainActor
    static func checkPDF(_ image: CGImage, rendered: CGImage) throws {
        func exportedPage(_ image: CGImage) throws -> CGImage {
            let data = try sheetPDF(image)
            let pdf = CGPDFDocument(CGDataProvider(data: data as CFData)!)!
            let page = pdf.page(at: 1)!
            precondition(pdf.numberOfPages == 1 && page.getBoxRect(.mediaBox) == letter)
            let pageBitmap = bitmap(612, 792)
            pageBitmap.setFillColor(gray: 1, alpha: 1)
            pageBitmap.fill(letter)
            pageBitmap.drawPDFPage(page)
            return pageBitmap.makeImage()!
        }

        precondition(printArea.midX == letter.midX && printArea.midY == letter.midY)
        precondition(printArea.width == 8 * 72 && abs(printArea.height - 8 * 72 * 11 / 8.5) < 0.001)
        let proof = try exportedPage(image)
        // Equal 18 pt side margins and 23.29 pt top and bottom margins.
        precondition(rgb(proof, 100, 22) == 0xffffff && rgb(proof, 100, 24) == 0xff0000)
        precondition(rgb(proof, 100, 767) == 0x0000ff && rgb(proof, 100, 769) == 0xffffff)
        precondition(rgb(proof, 17, 600) == 0xffffff && rgb(proof, 19, 600) == 0x0000ff)
        precondition(rgb(proof, 593, 600) == 0x0000ff && rgb(proof, 595, 600) == 0xffffff)

        // The rotated sticker should land at the same physical coordinates as in print.
        let layout = try exportedPage(rendered)
        for (x, y) in [(160, 80), (160, 160), (120, 160)] {
            let px = Int(printArea.minX + CGFloat(x) * 72 / pixelsPerInch)
            let py = Int(printArea.minY + CGFloat(y) * 72 / pixelsPerInch)
            precondition(rgb(layout, px, py) == rgb(rendered, x, y))
        }
    }
}
