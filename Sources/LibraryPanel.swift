import SwiftUI

struct LibraryPanel: View {
    @ObservedObject var editor: Editor
    let library: Library
    @AppStorage("librarySort") private var sortOrder = LibrarySort.nameAscending
    @State private var folderEdit: FolderEdit?
    @FocusState private var searching: Bool

    var body: some View {
        let results = editor.artwork(sortedBy: sortOrder)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("Library").font(.title3.bold())
                Text("\(results.count)").font(.callout).monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                Button("New Category…", systemImage: "folder.badge.plus") { folderEdit = FolderEdit() }
                    .help("New category").disabled(editor.packing != nil)
                Menu("Library options", systemImage: "ellipsis.circle") {
                    Button("New Category…", systemImage: "folder.badge.plus") { folderEdit = FolderEdit() }
                        .disabled(editor.packing != nil)
                    Button("Rename Category…", systemImage: "pencil") { folderEdit = FolderEdit(original: editor.category) }
                        .disabled(editor.category.isEmpty || editor.category == libraryRoot || editor.packing != nil)
                    Divider()
                    Button("Show Library in Finder", systemImage: "folder") { NSWorkspace.shared.open(library.folder) }
                    Button("Open Another Library…", action: editor.chooseFolder)
                    Button("Open Default Library", action: editor.openDefaultLibrary)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Manage the library")
            }
            .buttonStyle(.borderless).labelStyle(.iconOnly).font(.title3).padding(.top, 16)

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search stickers", text: $editor.search).textFieldStyle(.plain).focused($searching)
                    .onExitCommand { editor.search = ""; searching = false }
                if !editor.search.isEmpty {
                    Button("Clear search", systemImage: "xmark.circle.fill") { editor.search = "" }
                        .buttonStyle(.plain).labelStyle(.iconOnly).foregroundStyle(.secondary)
                }
            }
            .padding(8).background(.quaternary, in: RoundedRectangle(cornerRadius: 9))
            .background(Button("Find") { searching = true }.keyboardShortcut("f").hidden())

            HStack(spacing: 8) {
                Picker("Category", selection: $editor.category) {
                    Text("All categories").tag("")
                    Divider()
                    ForEach(library.categories, id: \.self) { Text(categoryTitle($0)).tag($0) }
                }.labelsHidden().frame(maxWidth: .infinity, alignment: .leading)
                Menu("Sort stickers", systemImage: "arrow.up.arrow.down") {
                    Picker("Sort by", selection: $sortOrder) {
                        ForEach(LibrarySort.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.inline)
                }
                .labelStyle(.iconOnly).menuIndicator(.hidden).fixedSize().help("Sort by \(sortOrder.rawValue)")
            }

            Picker("Filter stickers", selection: $editor.filter) {
                ForEach(LibraryFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()

            ScrollView {
                LazyVGrid(columns: [.init(.flexible()), .init(.flexible())], spacing: 14) {
                    ForEach(results) { art in
                        LibraryTile(editor: editor, library: library, art: art)
                    }
                }
                if results.isEmpty { emptyResults }
            }
            .id([editor.category, editor.filter.rawValue, sortOrder.rawValue, editor.search])
            Button(action: editor.importPNGs) {
                Label("Add PNGs…", systemImage: "plus").frame(maxWidth: .infinity)
            }.controlSize(.large).padding(.bottom, 14)
        }
        .padding(.horizontal, 14)
        .sheet(item: $folderEdit) { edit in
            CategoryDialog(editor: editor, original: edit.original)
        }
    }

    private var emptyResults: some View {
        VStack(spacing: 10) {
            if !editor.search.isEmpty {
                Text("No matching stickers")
            } else if editor.filter == .favorites {
                Image(systemName: "star").font(.title2)
                Text("Star stickers in the library to find them here.")
            } else if editor.filter == .onSheet {
                Text("No stickers from this view are on the sheet.")
            } else {
                Text(library.catalog.isEmpty ? "Add PNGs to start your library." : "Add PNGs here or right-click a sticker to move it into this category.")
            }
            if !editor.search.isEmpty || editor.filter != .all || !editor.category.isEmpty {
                Button("Show all stickers") {
                    editor.search = ""
                    editor.category = ""
                    editor.filter = .all
                }.buttonStyle(.link)
            }
        }
        .foregroundStyle(.secondary).multilineTextAlignment(.center).padding(16)
    }
}

private struct LibraryTile: View {
    @ObservedObject var editor: Editor
    let library: Library
    let art: Artwork
    @State private var hovering = false

    var body: some View {
        let favorite = editor.favorites.contains(art.file)
        let action = favorite ? "Remove from Favorites" : "Add to Favorites"
        let selected = editor.selected?.file == art.file
        Button { editor.add(art) } label: {
            VStack(spacing: 6) {
                Image(nsImage: library.thumbnail(art))
                    .resizable().scaledToFit().frame(width: 78, height: 78)
                    .rotationEffect(.degrees(art.angle))
                    .frame(maxWidth: .infinity).frame(height: 90)
                    .background(.white, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(selected || hovering ? Color.accentColor : .secondary.opacity(0.2),
                                      lineWidth: selected ? 3 : 1))
                Text(art.name).lineLimit(2, reservesSpace: true).font(.caption)
                    .multilineTextAlignment(.center).truncationMode(.middle)
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain).help("Add \(art.name) · Right-click to organize")
        .overlay(alignment: .topTrailing) {
            if favorite || hovering {
                Button { editor.toggleFavorite(art) } label: {
                    Image(systemName: favorite ? "star.fill" : "star")
                        .font(.caption.bold()).foregroundStyle(favorite ? Color.orange : .black.opacity(0.65))
                        .frame(width: 22, height: 22).background(.white, in: Circle())
                        .shadow(color: .black.opacity(0.16), radius: 2, y: 1)
                }
                .buttonStyle(.plain).padding(5).accessibilityLabel(action).help(action)
            }
        }
        .onHover { hovering = $0 }
        .contextMenu {
            Button(action, systemImage: favorite ? "star.slash" : "star") { editor.toggleFavorite(art) }
            Menu("Move to Category", systemImage: "folder") {
                ForEach(library.categories.filter { $0 != libraryRoot } + [libraryRoot], id: \.self) { category in
                    Button(categoryTitle(category)) {
                        do { try editor.move(art, to: category) }
                        catch { editor.error = error.localizedDescription }
                    }.disabled(category == art.category)
                }
            }.disabled(editor.packing != nil)
            Button("Rename…", systemImage: "pencil") { editor.renaming = art }.disabled(editor.packing != nil)
            Divider()
            Button("Show in Finder", systemImage: "magnifyingglass") {
                NSWorkspace.shared.activateFileViewerSelecting([library.folder.appendingPathComponent(art.file)])
            }
        }
    }
}

private struct FolderEdit: Identifiable {
    var original = ""
    var id: String { original }
}

private struct CategoryDialog: View {
    @ObservedObject var editor: Editor
    let original: String
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var error: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(original.isEmpty ? "New Category" : "Rename Category", systemImage: "folder")
                .font(.title3.bold())
            TextField("Category name", text: $name).focused($focused)
                .controlSize(.large).onChange(of: name) { error = nil }
            if let error {
                Text(error).foregroundStyle(.red)
            } else {
                Text(original.isEmpty ? "Creates a folder in this library. Add PNGs or right-click a sticker to move it here." :
                        "This renames the folder in Finder with everything inside it. Stickers on your sheet will stay linked.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(original.isEmpty ? "Create" : "Rename") {
                    do {
                        if original.isEmpty { try editor.createCategory(name) }
                        else { try editor.renameCategory(original, to: name) }
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || name == original)
            }
        }
        .padding(22).frame(width: 370)
        .onAppear { name = original; focused = true }
    }
}
