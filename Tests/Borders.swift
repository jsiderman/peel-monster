import AppKit

extension Check {
    @MainActor
    static func checkAdjustableBorders(_ folder: URL) throws {
        let dir = folder.appendingPathComponent("Adjustable")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        let square = bitmap(100, 100)
        square.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        square.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
        let png = NSBitmapImageRep(cgImage: square.makeImage()!).representation(using: .png, properties: [:])!
        try png.write(to: dir.appendingPathComponent("Square.png"))
        let lib = try Library(folder: dir)
        let art = lib.catalog[0]
        let old = """
        [{"id":"B70CB4A8-9974-4E32-AAB8-824174B0A7E9","file":"Square.png","x":0,"y":0,"width":320,"height":320,"angle":0,"addOutline":true}]
        """
        try Data(old.utf8).write(to: dir.appendingPathComponent("Working Sheet.stickers"))
        let original = try lib.load()[0]
        precondition(original.borderPixels == 40)
        // Identical file and finished dimensions must not share a cached border.
        var item = original
        for width in [40, 0, 1, 80, 17] {
            try item.setBorder(width)
            precondition(item.bounds == original.bounds && item.borderPixels == width)
            let image = lib.sticker(item)!
            for x in 0...(width + 3) {
                let expected = x < 3 ? 0x000000ff : (x < width + 3 ? 0xffffffff : 0xff0000ff)
                precondition(rgba(image, x, 160) == expected)
            }
        }
        item.id = UUID()
        item.x = 500
        item.angle = 90
        let sheetImage = try lib.render([original, item])
        precondition(rgb(sheetImage, 42, 160) == 0xffffff && rgb(sheetImage, 43, 160) == 0xff0000)
        precondition(rgb(sheetImage, 519, 160) == 0xffffff && rgb(sheetImage, 520, 160) == 0xff0000)
        try lib.save([item])
        let reloaded = try Library(folder: dir).load()
        precondition(reloaded == [item])

        var card = Artwork(file: "Card.png", name: "Card", width: 200, height: 100, addOutline: true)
            .centered(border: 20)
        precondition(card.borderPixels == 20 && abs(card.width - 3 * pixelsPerInch) < 0.0001)
        card.angle = 90
        let before = card
        try card.setBorder(65)
        precondition(card.angle == 90 && card.center == before.center && card.width == before.width)
        card.setInches(2, horizontal: false)
        precondition(card.borderPixels == 65 && abs(card.bounds.height - 2 * pixelsPerInch) < 0.0001)
        precondition(abs(card.artworkWidth / card.artworkHeight - 2) < 0.0001)
        card.setInches(0.5, horizontal: false)
        let small = card
        for invalid in [-1, 81, 80] {
            do {
                try card.setBorder(invalid)
                preconditionFailure("Invalid border accepted")
            } catch is SheetError { precondition(card == small) }
        }
        var baked = Placement(file: "Baked.png", x: 0, y: 0, width: 200, height: 100)
        precondition((try? baked.setBorder(20)) == nil)

        let custom = art.centered(border: 23)
        let copies = try packSheet([custom], images: [custom.id.uuidString: lib.sticker(custom)!], fillWith: custom.id)
        precondition(copies.count > 1 && copies.allSatisfy { $0.borderPixels == 23 })
    }
}
