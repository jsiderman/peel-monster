import AppKit

extension Check {
    @MainActor
    static func checkEditor(_ folder: URL) throws {
        let suite = UUID().uuidString
        let prefs = UserDefaults(suiteName: suite)!
        defer { prefs.removePersistentDomain(forName: suite) }
        let root = folder.appendingPathComponent("My Library")
        try Library.installStarter(from: URL(fileURLWithPath: "Starter"), at: root)
        let editor = Editor(preferences: prefs)
        let us = Locale(identifier: "en_US"), de = Locale(identifier: "de_DE")
        precondition(editor.measurement("2.5", locale: us) == 2.5)
        precondition(editor.measurement(".125", locale: us) == 0.125)
        precondition(editor.measurement("-2,5", locale: de) == -2.5)
        precondition(editor.error == nil)
        for (text, locale) in [("2 1/2", us), ("1/8", us), ("3in", us), ("0,125", us),
                               ("0.125", de), ("1,2 mm", de), ("NaN", us), ("-∞", us), ("1e999", us)] {
            precondition(editor.measurement(text, locale: locale) == nil && editor.error != nil)
            editor.error = nil
        }
        let undo = UndoManager()
        undo.groupsByEvent = false
        editor.undoManager = undo
        editor.open(root)
        let art = editor.library!.catalog[0]
        let original = editor.items
        editor.toggleFavorite(art)
        editor.filter = .favorites
        precondition(editor.artwork(sortedBy: .nameAscending).map(\.file) == [art.file])
        editor.search = "nonexistent"
        precondition(editor.artwork(sortedBy: .newest).isEmpty)
        try editor.createCategory("Print jobs")
        precondition(editor.category == "Print jobs" && editor.search.isEmpty && editor.filter == .all)
        undo.beginUndoGrouping()
        try editor.move(art, to: "Print jobs")
        undo.endUndoGrouping()
        let moved = editor.library!.catalog.first { $0.name == art.name }!
        precondition(editor.favorites == [moved.file] && editor.items.contains { $0.file == moved.file })
        undo.undo()
        precondition(editor.items == original && editor.favorites == [art.file])
        undo.redo()
        precondition(editor.favorites == [moved.file])
        undo.beginUndoGrouping()
        try editor.renameCategory("Print jobs", to: "Orders")
        undo.endUndoGrouping()
        let updated = editor.library!.catalog.first { $0.name == art.name }!
        precondition(updated.category == "Orders" && editor.favorites == [updated.file])
        undo.beginUndoGrouping()
        try editor.rename(updated, to: "Favorite")
        undo.endUndoGrouping()
        editor.open(root)
        precondition(editor.favorites == ["Orders/Favorite.png"])
        editor.filter = .onSheet
        precondition(editor.artwork(sortedBy: .nameAscending).count == 7)
        let first = editor.items[0]
        editor.selection = first.id
        undo.beginUndoGrouping()
        editor.changeBorder(20)
        undo.endUndoGrouping()
        precondition(editor.selected?.borderPixels == 20 && editor.items.dropFirst().allSatisfy { $0.borderPixels == 40 })
        let mixed = editor.items
        undo.beginUndoGrouping()
        editor.applyBorderToSheet()
        undo.endUndoGrouping()
        precondition(editor.items.allSatisfy { $0.borderPixels == 20 })
        undo.undo()
        precondition(editor.items == mixed)
        let reopened = try Library(folder: root).load()
        precondition(reopened == mixed)
        editor.newBorder = 20
        let other = Editor(preferences: prefs)
        let second = folder.appendingPathComponent("Other Library")
        try Library.installStarter(from: URL(fileURLWithPath: "Starter"), at: second)
        // Avoid starting a sheet somewhere it cannot be saved.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: second.path)
        if !FileManager.default.isWritableFile(atPath: second.path) {
            editor.open(second)
            precondition(editor.library?.folder == root && editor.items == mixed && editor.error != nil)
            editor.error = nil
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: second.path)
        other.open(second)
        precondition(other.newBorder == 20 && other.favorites.isEmpty)
        precondition(other.items.allSatisfy { $0.borderPixels == 40 })
        other.items = []
        other.filter = .onSheet
        precondition(other.artwork(sortedBy: .newest).isEmpty)
        other.add(art)
        precondition(other.selected?.borderPixels == 20)
        other.duplicate()
        precondition(other.items.count == 2 && other.artwork(sortedBy: .newest).count == 1)
        precondition(other.items.allSatisfy { $0.borderPixels == 20 })
        precondition(other.error == nil && editor.error == nil)
    }
}
