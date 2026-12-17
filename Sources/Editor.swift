import SwiftUI

@MainActor
final class Editor: ObservableObject {
    @Published var library: Library?
    @Published var items = [Placement]()
    @Published var selection: UUID?
    @Published var error: String?
    @Published var search = ""
    @Published var category = ""
    @Published var renaming: Artwork?
    @Published var packing: Task<[Placement], Error>?
    @Published var unsaved = false
    // After closing a fit preview, macOS can briefly have no key window.
    weak var undoManager: UndoManager?

    var selected: Placement? { items.first { $0.id == selection } }
    func artwork(sortedBy order: LibrarySort) -> [Artwork] {
        guard let library else { return [] }
        return library.sortedCatalog(order).filter {
            (category.isEmpty || category == $0.category) &&
            (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search))
        }
    }

    func rename(_ art: Artwork, to name: String, restoring: Artwork? = nil) throws {
        guard let library else { return }
        let result = try library.rename(art, to: name, placements: items, restoring: restoring)
        guard result.library !== library else { return }
        let renamed = result.renamed
        self.library = result.library
        items = result.placements
        if !search.isEmpty && !renamed.name.localizedCaseInsensitiveContains(search) { search = "" }
        // Restore the exact old path on undo, including Photoshop's numbered filenames.
        undoManager?.registerUndo(withTarget: self) { editor in
            do { try editor.rename(renamed, to: art.name, restoring: art) }
            catch {
                editor.undoManager?.removeAllActions(withTarget: editor)
                editor.error = error.localizedDescription
            }
        }
        undoManager?.setActionName("Rename Sticker")
    }

    func loadLibrary() {
        if let recent = UserDefaults.standard.url(forKey: "lastStickerFolder"),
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
            if unsaved { try library?.save(items) }
            let next = try Library(folder: url)
            let layout = try next.load()
            undoManager?.removeAllActions(withTarget: self)
            selection = nil
            search = ""
            category = ""
            library = next
            items = layout
            unsaved = false
            UserDefaults.standard.set(url, forKey: "lastStickerFolder")
        } catch { self.error = error.localizedDescription }
    }

    func importPNGs() {
        guard let library else { return }
        let folder = library.folder
        let group = category.isEmpty ? "Imports" : category
        let target = group == "Unfiled" ? folder : folder.appendingPathComponent(group)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png]
        panel.allowsMultipleSelection = true
        panel.message = "Add artwork to \(group). Peel Monster adds a white border and black cut line automatically."
        panel.prompt = "Add to Library"
        guard panel.runModal() == .OK else { return }
        do {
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
        NSApp.keyWindow?.makeFirstResponder(nil)
        insert(art.centered())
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
        NSApp.keyWindow?.makeFirstResponder(nil)
        guard var item = selected else { return }
        item.id = UUID()
        if item.bounds.maxY + 60 >= sheet.height { item.y = max(0, item.y - 60) }
        insert(item)
    }

    func remove() { replace(with: items.filter { $0.id != selection }) }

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
        guard let library, !items.isEmpty, packing == nil, !fill || selected != nil else { return }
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

    func printCurrentSheet() {
        NSApp.keyWindow?.makeFirstResponder(nil)
        guard let library, !items.isEmpty, packing == nil else { return }
        do {
            let conflicts = cutConflicts(items, images: try imagesForLayout(library), gap: 1)
            if !conflicts.isEmpty {
                let alert = NSAlert()
                alert.messageText = "Check the cut lines before printing"
                alert.informativeText = "These stickers touch, overlap or extend off the sheet. Move them apart or try Auto Arrange.\n\n" +
                    summary(items.filter { conflicts.contains($0.id) }, library)
                alert.addButton(withTitle: "Go Back")
                alert.addButton(withTitle: "Continue to Print…")
                guard alert.runModal() == .alertSecondButtonReturn else { return }
            }
            printSheet(try library.render(items))
        }
        catch { self.error = error.localizedDescription }
    }
}
