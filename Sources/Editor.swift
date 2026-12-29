import SwiftUI

enum LibraryFilter: String, CaseIterable {
    case all = "All"
    case favorites = "Favorites"
    case onSheet = "On sheet"
}

@MainActor
final class Editor: ObservableObject {
    @Published var library: Library?
    @Published var items = [Placement]()
    @Published var selection: UUID?
    @Published var error: String?
    @Published var search = ""
    @Published var category = ""
    @Published var filter = LibraryFilter.all
    @Published private(set) var favorites = Set<String>()
    @Published private(set) var conflicts: Set<UUID>?
    @Published var newBorder: Int {
        didSet { preferences.set(newBorder, forKey: "newBorder") }
    }
    @Published var renaming: Artwork?
    @Published var packing: Task<[Placement], Error>?
    @Published var unsaved = false
    // After closing a fit preview, macOS can briefly have no key window.
    weak var undoManager: UndoManager?

    private let preferences: UserDefaults

    init(preferences: UserDefaults = .standard) {
        self.preferences = preferences
        let stored = preferences.object(forKey: "newBorder") as? Int ?? defaultBorder
        newBorder = borderRange.contains(stored) ? stored : defaultBorder
    }

    private func favoriteKey(_ library: Library) -> String { "favorites-" + library.folder.path }

    private func saveFavorites(_ files: Set<String>) {
        guard let library else { return }
        favorites = files
        preferences.set(files.sorted(), forKey: favoriteKey(library))
    }

    private func updateFavorite(_ art: Artwork, to renamed: Artwork) {
        if favorites.contains(art.file) {
            saveFavorites(favorites.subtracting([art.file]).union([renamed.file]))
        }
    }

    func toggleFavorite(_ art: Artwork) {
        saveFavorites(favorites.symmetricDifference([art.file]))
    }

    var selected: Placement? { items.first { $0.id == selection } }

    func artwork(sortedBy order: LibrarySort) -> [Artwork] {
        guard let library else { return [] }
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        var onSheet = Set(items.map(\.file))
        if filter == .onSheet {
            for art in library.artwork where art.category == ".Layouts" && onSheet.contains(art.file) {
                if let entry = library.catalogEntry(for: art) { onSheet.insert(entry.file) }
            }
        }
        return library.sortedCatalog(order).filter { art in
            guard category.isEmpty || category == art.category,
                  query.isEmpty || art.name.localizedCaseInsensitiveContains(query) else { return false }
            switch filter {
            case .all: return true
            case .favorites: return favorites.contains(art.file)
            case .onSheet: return onSheet.contains(art.file)
            }
        }
    }

    func createCategory(_ name: String) throws {
        guard let library else { return }
        self.library = try library.createCategory(name)
        category = name.trimmingCharacters(in: .whitespacesAndNewlines)
        filter = .all
        search = ""
    }

    func renameCategory(_ old: String, to proposed: String) throws {
        guard let library else { return }
        let name = proposed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard old != name else { return }
        let result = try library.renameCategory(old, to: name, placements: items)
        self.library = result.library
        items = result.placements
        if category == old { category = name }
        saveFavorites(Set(favorites.map { $0.hasPrefix(old + "/") ? name + $0.dropFirst(old.count) : $0 }))
        registerLibraryUndo("Rename Category") { try $0.renameCategory(name, to: old) }
    }

    func move(_ art: Artwork, to destination: String) throws {
        guard let library, destination != art.category else { return }
        let result = try library.move(art, to: destination, placements: items)
        self.library = result.library
        items = result.placements
        if !result.library.categories.contains(category) { category = "" }
        let moved = result.renamed
        updateFavorite(art, to: moved)
        registerLibraryUndo("Move Sticker") { try $0.move(moved, to: art.category) }
    }

    private func registerLibraryUndo(_ title: String, _ action: @escaping @MainActor (Editor) throws -> Void) {
        undoManager?.registerUndo(withTarget: self) { editor in
            do { try action(editor) }
            catch {
                editor.undoManager?.removeAllActions(withTarget: editor)
                editor.error = error.localizedDescription
            }
        }
        undoManager?.setActionName(title)
    }

    func rename(_ art: Artwork, to name: String, restoring: Artwork? = nil) throws {
        guard let library else { return }
        let result = try library.rename(art, to: name, placements: items, restoring: restoring)
        guard result.library !== library else { return }
        let renamed = result.renamed
        self.library = result.library
        items = result.placements
        if !search.isEmpty && !renamed.name.localizedCaseInsensitiveContains(search) { search = "" }
        updateFavorite(art, to: renamed)
        // Restore the exact old path on undo, including Photoshop's numbered filenames.
        registerLibraryUndo("Rename Sticker") { try $0.rename(renamed, to: art.name, restoring: art) }
    }

    func loadLibrary() {
        if let recent = preferences.url(forKey: "lastStickerFolder"),
           FileManager.default.fileExists(atPath: recent.path) { open(recent); return }
        openDefaultLibrary()
    }

    func openDefaultLibrary() {
        do {
            let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                       appropriateFor: nil, create: true)
            let folder = support.appendingPathComponent("Peel Monster/Library", isDirectory: true)
            guard let starter = Bundle.main.url(forResource: "Starter", withExtension: nil) else {
                throw SheetError("The sample library is missing. Rebuild Peel Monster or open a folder of PNGs.")
            }
            try Library.installStarter(from: starter, at: folder)
            open(folder)
        } catch { self.error = error.localizedDescription }
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.message = "Choose the exported folder or a folder of PNGs. The app will save Working Sheet.stickers here."
        panel.prompt = "Use Folder"
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }

    func open(_ url: URL) {
        do {
            guard FileManager.default.isWritableFile(atPath: url.path) else {
                throw SheetError("Peel Monster needs to save your sheet in this folder. Open a writable copy of the library.")
            }
            if unsaved { try library?.save(items) }
            let next = try Library(folder: url)
            let layout = try next.load()
            undoManager?.removeAllActions(withTarget: self)
            selection = nil
            search = ""
            category = ""
            filter = .all
            favorites = Set(preferences.stringArray(forKey: favoriteKey(next)) ?? [])
            library = next
            items = layout
            unsaved = false
            preferences.set(url, forKey: "lastStickerFolder")
        } catch { self.error = error.localizedDescription }
    }

    func importPNGs() {
        guard let library else { return }
        let folder = library.folder
        let group = category.isEmpty ? "Imports" : category
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png]
        panel.allowsMultipleSelection = true
        panel.message = "Add artwork to \(categoryTitle(group)). Peel Monster adds a white border and black cut line automatically."
        panel.prompt = "Add to Library"
        guard panel.runModal() == .OK else { return }
        do {
            let target = try library.categoryFolder(group)
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            for url in panel.urls {
                let destination = target.appendingPathComponent(url.lastPathComponent)
                if url.standardizedFileURL != destination.standardizedFileURL {
                    guard let image = Library.readPNG(url),
                          trimTransparentEdges(image) != nil else {
                        throw SheetError("No visible artwork in \(url.lastPathComponent).")
                    }
                    try FileManager.default.copyItem(at: url, to: destination)
                }
            }
        } catch { self.error = error.localizedDescription }
        do {
            self.library = try Library(folder: folder)
            filter = .all
            search = ""
        } catch { self.error = error.localizedDescription }
    }

    func commit(from old: [Placement]) {
        guard items != old else { return }
        undoManager?.registerUndo(withTarget: self) { $0.replace(with: old) }
        do {
            try library?.save(items)
            unsaved = false
        } catch {
            unsaved = true
            self.error = "Working sheet could not be saved. \(error.localizedDescription)"
        }
    }

    func replace(with next: [Placement]) {
        let old = items
        items = next
        if selected == nil { selection = nil }
        commit(from: old)
    }

    func add(_ art: Artwork) {
        NSApp?.keyWindow?.makeFirstResponder(nil)
        insert(art.centered(border: newBorder))
    }

    private func insert(_ sticker: Placement) {
        var copy = sticker
        while items.contains(where: { $0.center == copy.center }) && copy.bounds.maxY + 60 < sheet.height {
            copy.y += 60
            if copy.bounds.maxX + 60 < sheet.width { copy.x += 60 }
        }
        replace(with: items + [copy])
        selection = copy.id
    }

    func duplicate() {
        NSApp?.keyWindow?.makeFirstResponder(nil)
        guard var item = selected else { return }
        item.id = UUID()
        if item.bounds.maxY + 60 >= sheet.height { item.y = max(0, item.y - 60) }
        insert(item)
    }

    func remove() { replace(with: items.filter { $0.id != selection }) }

    func measurement(_ text: String, locale: Locale = .current) -> CGFloat? {
        // Double's FormatStyle can accept a prefix, turning “2 1/2” into 2.
        let format = NumberFormatter()
        format.locale = locale
        format.numberStyle = .decimal
        format.usesGroupingSeparator = false
        guard let number = format.number(from: text)?.doubleValue, number.isFinite else {
            let example = 0.125.formatted(.number.locale(locale))
            error = "Enter a decimal number such as \(example), without fractions or units. The previous value was kept."
            return nil
        }
        return number
    }

    func edit(_ change: (inout Placement) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == selection }) else { return }
        var item = items[index]
        change(&item)
        guard min(item.artworkWidth, item.artworkHeight) >= 2 else {
            error = "Choose a larger size so the artwork fits inside the cut line."
            return
        }
        guard item.bounds.width <= sheet.width + 0.001, item.bounds.height <= sheet.height + 0.001 else {
            error = "That size won’t fit on the sheet at this angle."
            return
        }
        item.keepInside()
        let old = items
        items[index] = item
        commit(from: old)
    }

    func changeBorder(_ pixels: Int, previewFrom before: [Placement]? = nil) {
        guard let index = items.firstIndex(where: { $0.id == selection }) else { return }
        var item = before?.first { $0.id == selection } ?? items[index]
        guard pixels != items[index].borderPixels else { return }
        do {
            try item.setBorder(pixels)
            let old = items
            items[index] = item
            if before == nil { commit(from: old) }
        } catch { if before == nil { self.error = error.localizedDescription } }
    }

    func applyBorderToSheet() {
        guard let selected else { return }
        var updated = items
        do {
            for i in updated.indices where updated[i].addOutline {
                try updated[i].setBorder(selected.borderPixels)
            }
            replace(with: updated)
        } catch { self.error = "The full sheet could not be updated. " + error.localizedDescription }
    }

    func checkSpacing() async {
        conflicts = nil
        guard let library, !items.isEmpty else { return }
        do {
            try await Task.sleep(for: .milliseconds(250))
            let sheet = items
            let images = try imagesForLayout(library)
            let result = await Task.detached(priority: .utility) {
                cutConflicts(sheet, images: images, gap: cutGap)
            }.value
            if !Task.isCancelled, items == sheet, self.library === library { conflicts = result }
        } catch is CancellationError {
            return
        } catch { self.error = error.localizedDescription }
    }

    private func imagesForLayout(_ library: Library) throws -> [String: CGImage] {
        var images = [String: CGImage]()
        for item in items {
            guard let image = library.sticker(item) else { throw SheetError("Cannot read \(item.file).") }
            images[item.id.uuidString] = image
        }
        return images
    }

    func arrange(fill: Bool = false) {
        NSApp.keyWindow?.makeFirstResponder(nil)
        guard error == nil, let library, !items.isEmpty, packing == nil, !fill || selected != nil else { return }
        let before = items
        let source = fill ? selection : nil
        do {
            let images = try imagesForLayout(library)
            let job = Task.detached(priority: .userInitiated) {
                try packSheet(before, images: images, fillWith: source)
            }
            packing = job
            Task {
                defer { packing = nil }
                do {
                    let result = try await job.value
                    guard !job.isCancelled, self.library === library, items == before else { return }
                    if fill && result.count <= before.count {
                        error = result.count < before.count ?
                            "Try Auto Arrange first. The current stickers didn’t all fit." :
                            "No room found for another copy at this size. Your sheet hasn’t changed."
                        return
                    }
                    if result.count < before.count {
                        let kept = Set(result.map(\.id))
                        let omitted = before.filter { !kept.contains($0.id) }
                        let alert = NSAlert()
                        alert.messageText = "Found room for \(result.count) of \(before.count) stickers"
                        alert.informativeText = "This leaves \(omitted.count) off this sheet. All designs stay in your library. You can undo this change.\n\nLeft out\n" + summary(omitted, library)
                        let preview = NSImageView(frame: NSRect(x: 0, y: 0, width: 220, height: 240))
                        preview.image = NSImage(cgImage: try library.render(result), size: .zero)
                        preview.imageScaling = .scaleProportionallyDown
                        alert.accessoryView = preview
                        alert.addButton(withTitle: "Keep Current Sheet").keyEquivalent = "\r"
                        alert.addButton(withTitle: "Use \(result.count) Stickers")
                        guard alert.runModal() == .alertSecondButtonReturn else { return }
                    }
                    replace(with: result)
                } catch is CancellationError {
                    return
                } catch { self.error = error.localizedDescription }
            }
        } catch { self.error = error.localizedDescription }
    }

    private func summary(_ stickers: [Placement], _ library: Library) -> String {
        let groups = Dictionary(grouping: stickers) { item in
            library.artwork.first { $0.file == item.file }?.name ?? item.file
        }
        let lines = groups.keys.sorted().map { "\(groups[$0]!.count) × \($0)" }
        return lines.prefix(6).joined(separator: "\n") + (lines.count > 6 ? "\n…and \(lines.count - 6) more designs" : "")
    }

    func printCurrentSheet() { outputSheet(pdf: false) }
    func exportPDF() { outputSheet(pdf: true) }

    private func outputSheet(pdf: Bool) {
        NSApp.keyWindow?.makeFirstResponder(nil)
        guard error == nil, let library, !items.isEmpty, packing == nil else { return }
        do {
            let conflicts = cutConflicts(items, images: try imagesForLayout(library), gap: cutGap)
            if !conflicts.isEmpty {
                let alert = NSAlert()
                alert.messageText = "Check the cut lines"
                alert.informativeText = "These stickers have less than 0.025 in of clearance or extend off the sheet. Move them apart or try Auto Arrange.\n\n" +
                    summary(items.filter { conflicts.contains($0.id) }, library)
                alert.addButton(withTitle: "Go Back")
                alert.addButton(withTitle: pdf ? "Continue to Export…" : "Continue to Print…")
                guard alert.runModal() == .alertSecondButtonReturn else { return }
            }
            if pdf {
                let panel = NSSavePanel()
                panel.allowedContentTypes = [.pdf]
                panel.nameFieldStringValue = "Sticker Sheet.pdf"
                panel.prompt = "Export"
                guard panel.runModal() == .OK, let url = panel.url else { return }
                try sheetPDF(library.render(items)).write(to: url, options: .atomic)
            } else {
                printSheet(try library.render(items))
            }
        } catch { self.error = error.localizedDescription }
    }
}
