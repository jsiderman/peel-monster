import AppKit

extension Check {
    @MainActor
    static func checkCategories(_ folder: URL) throws {
        let root = folder.appendingPathComponent("Categories")
        let fm = FileManager.default
        for name in ["Space", ".Layouts"] {
            try fm.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        let png = try Data(contentsOf: folder.appendingPathComponent("1.png"))
        for file in ["Space/001.png", "Space/Comet.png", ".Layouts/Copy.png", "Comet.png"] {
            try png.write(to: root.appendingPathComponent(file))
        }
        let manifest = """
        [{"file":"Space/001.png","name":"Moon","x":1,"y":2,"width":200,"height":140,"visible":true,"addOutline":true},
         {"file":".Layouts/Copy.png","name":"Moon","x":3,"y":4,"width":200,"height":140,"visible":true,"addOutline":true}]
        """
        try Data(manifest.utf8).write(to: root.appendingPathComponent("Sheet.json"))
        try fm.createSymbolicLink(at: root.appendingPathComponent("Link"), withDestinationURL: folder)
        let original = try Library(folder: root)
        precondition(original.categories == ["Space", libraryRoot])
        // A Finder folder called Unfiled is distinct from loose PNGs, even through Undo.
        let finder = folder.appendingPathComponent("Finder")
        try fm.createDirectory(at: finder.appendingPathComponent("Unfiled"), withIntermediateDirectories: true)
        try png.write(to: finder.appendingPathComponent("Unfiled/Star.png"))
        try png.write(to: finder.appendingPathComponent("Moon.png"))
        let external = try Library(folder: finder)
        let star = external.catalog.first { $0.name == "Star" }!
        let moonFolder = external.catalog.first { $0.name == "Moon" }!.category
        precondition(star.category != moonFolder)
        let toRoot = try external.move(star, to: moonFolder, placements: [])
        let toFolder = try toRoot.library.move(toRoot.renamed, to: star.category, placements: [])
        precondition(toRoot.renamed.file == "Star.png" && toFolder.renamed.file == star.file)
        precondition((try? external.createCategory("Today.rtfd")) == nil)
        precondition(!fm.fileExists(atPath: finder.appendingPathComponent("Today.rtfd").path))
        let lib = try original.createCategory("  Night sky  ")
        precondition(lib.categories == ["Night sky", "Space", libraryRoot])
        for bad in ["", "../Escape", "Extra/path", "Link", "All categories", "Unfiled", ".Layouts", "Sky.app", "space"] {
            precondition((try? lib.createCategory(bad)) == nil)
        }
        let moon = lib.catalog.first { $0.name == "Moon" }!
        let comet = lib.catalog.first { $0.file == "Space/Comet.png" }!
        var expected = lib.initial + [moon.centered(), comet.centered()]
        try lib.save(expected)
        // Even a previously valid category may have changed in Finder.
        let imports = try lib.createCategory("Imports")
        let path = root.appendingPathComponent("Imports")
        try fm.moveItem(at: path, to: root.appendingPathComponent("Other"))
        try fm.createSymbolicLink(at: path, withDestinationURL: folder)
        precondition((try? imports.categoryFolder("Imports")) == nil)
        precondition((try? imports.move(moon, to: "Imports", placements: expected)) == nil)
        for bad in ["Link", ".Layouts", "../Escape", "Missing"] {
            precondition((try? lib.move(moon, to: bad, placements: expected)) == nil)
        }
        precondition((try? lib.move(comet, to: libraryRoot, placements: expected)) == nil)
        precondition((try? lib.renameCategory("Space", to: "Night sky", placements: expected)) == nil)
        precondition((try? lib.renameCategory(libraryRoot, to: "Other", placements: expected)) == nil)

        // Renaming a category also updates unlisted imports and every on-sheet copy.
        let renamed = try lib.renameCategory("Space", to: "Planets", placements: expected)
        expected[0].file = "Planets/001.png"
        expected[2].file = "Planets/001.png"
        expected[3].file = "Planets/Comet.png"
        precondition(renamed.placements == expected)
        let item = renamed.library.catalog.first { $0.name == "Moon" }!
        let moved = try renamed.library.move(item, to: "Night sky", placements: expected)
        expected[0].file = "Night sky/001.png"
        expected[2].file = "Night sky/001.png"
        precondition(moved.placements == expected && moved.renamed.name == "Moon")
        let reopened = try Library(folder: root)
        let saved = try reopened.load()
        precondition(saved == expected && reopened.initial.map(\.file) == ["Night sky/001.png", ".Layouts/Copy.png"])
        let loose = try reopened.move(moved.renamed, to: libraryRoot, placements: saved)
        precondition(loose.renamed.file == "001.png")
        let undone = try loose.library.move(loose.renamed, to: "Night sky", placements: loose.placements)
        precondition(undone.placements == expected)

        // A failed layout write must put the folder and original layout back.
        let working = root.appendingPathComponent("Working Sheet.stickers")
        try fm.removeItem(at: working)
        try fm.createDirectory(at: working, withIntermediateDirectories: false)
        let failed = try? undone.library.renameCategory("Night sky", to: "New", placements: expected)
        precondition(failed == nil)
        let restored = try Library(folder: root)
        precondition(restored.initial.map(\.file) == reopened.initial.map(\.file))
        precondition(restored.categories == reopened.categories)
    }
}
