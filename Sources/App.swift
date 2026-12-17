import SwiftUI

@main
struct PeelMonster: App {
    @StateObject private var editor = Editor()

    var body: some Scene {
        Window("Peel Monster", id: "sheet") {
            Workspace(editor: editor)
                .frame(minWidth: 920, minHeight: 630)
                .onAppear {
                    // Use the bundled artwork even if the Dock cached an older build.
                    if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
                       let icon = NSImage(contentsOf: url) {
                        NSApp.applicationIconImage = icon
                    }
                    editor.loadLibrary()
                }
                .alert("Peel Monster", isPresented: Binding(
                    get: { editor.error != nil }, set: { if !$0 { editor.error = nil } }
                )) { Button("OK") { editor.error = nil } } message: { Text(editor.error ?? "") }
        }
        .defaultSize(width: 1220, height: 840)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open Library…", action: editor.chooseFolder).keyboardShortcut("o")
                Button("Open Default Library", action: editor.openDefaultLibrary)
                Divider()
                Button("Clear Sheet") { editor.replace(with: []) }.disabled(editor.items.isEmpty)
                Button("Add PNGs…", action: editor.importPNGs).keyboardShortcut("i").disabled(editor.library == nil)
            }
            CommandGroup(after: .pasteboard) {
                Button("Duplicate Sticker", action: editor.duplicate).keyboardShortcut("d")
                    .disabled(editor.selected == nil)
            }
            CommandGroup(replacing: .printItem) {
                Button("Print…", action: editor.printCurrentSheet).keyboardShortcut("p").disabled(editor.items.isEmpty)
            }
        }
    }
}

struct Workspace: View {
    @ObservedObject var editor: Editor
    @Environment(\.undoManager) private var undoManager
    @AppStorage("librarySort") private var sortOrder = LibrarySort.nameAscending

    var body: some View {
        Group {
            if let library = editor.library {
                HStack(spacing: 0) {
                    libraryPanel(library).frame(width: 256)
                    Divider()
                    VStack(spacing: 0) {
                        SheetCanvas(editor: editor)
                            .aspectRatio(8.5 / 11, contentMode: .fit)
                            .shadow(color: .black.opacity(0.18), radius: 9, y: 4)
                            .padding(24)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        Divider()
                        HStack {
                            Label("\(editor.items.count) on sheet", systemImage: "square.stack")
                            Spacer()
                            if let job = editor.packing {
                                ProgressView().controlSize(.small)
                                Text("Finding a fit…")
                                Button("Cancel") { job.cancel() }.buttonStyle(.link)
                            }
                            else if editor.unsaved { Text("Unsaved changes").foregroundStyle(.red) }
                            else { Text("US Letter  ·  8.5 × 11 in") }
                        }
                        .font(.callout).foregroundStyle(.secondary).padding(12)
                    }
                    .background(Color.purple.opacity(0.055))
                    Divider()
                    Inspector(editor: editor, library: library).frame(width: 246)
                }
                .sheet(item: $editor.renaming) { art in
                    RenameSticker(editor: editor, art: art, thumbnail: library.thumbnail(art))
                }
                .toolbar {
                    ToolbarItemGroup {
                        Button("Undo", systemImage: "arrow.uturn.backward") { undoManager?.undo() }
                            .disabled(undoManager?.canUndo != true).help("Undo (⌘Z)")
                        Button("Redo", systemImage: "arrow.uturn.forward") { undoManager?.redo() }
                            .disabled(undoManager?.canRedo != true).help("Redo (⇧⌘Z)")
                    }
                    ToolbarItem {
                        Menu("Sheet", systemImage: "ellipsis.circle") {
                            Button("Clear Sheet") { editor.replace(with: []) }.disabled(editor.items.isEmpty)
                            if !library.initial.isEmpty {
                                Button("Restore Original Layout") { editor.replace(with: library.initial) }
                            }
                            Divider()
                            Button("Show Library in Finder") { NSWorkspace.shared.open(library.folder) }
                            Button("Open Another Library…", action: editor.chooseFolder)
                            Button("Open Default Library", action: editor.openDefaultLibrary)
                        }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button { editor.arrange() } label: {
                            Label("Auto Arrange", systemImage: "rectangle.3.group").labelStyle(.titleAndIcon)
                        }
                        .help("Rotate and arrange at current sizes with at least 0.025 in between cut lines")
                        .disabled(editor.items.isEmpty || editor.packing != nil)
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button(action: editor.printCurrentSheet) { Label("Print…", systemImage: "printer").labelStyle(.titleAndIcon) }
                            .buttonStyle(.borderedProminent).disabled(editor.items.isEmpty || editor.packing != nil)
                    }
                }
            } else {
                VStack(spacing: 16) {
                    Image(systemName: "square.on.square.dashed").font(.system(size: 54)).foregroundStyle(.tint)
                    Text("Peel Monster").font(.largeTitle.bold())
                    Text("Choose a folder of sticker PNGs. Your layout saves in that folder as you work.")
                        .foregroundStyle(.secondary)
                    Button("Choose Library Folder…", action: editor.chooseFolder)
                        .controlSize(.large).buttonStyle(.borderedProminent)
                    Divider().frame(width: 374).padding(.vertical, 10)
                    Text("Starting from Photoshop?").font(.headline)
                    Text("Open the print sheet and choose File → Scripts → Browse.\nRun Export Stickers.jsx, then choose the folder it creates here.")
                        .multilineTextAlignment(.center).foregroundStyle(.secondary).lineSpacing(3)
                    if let script = Bundle.main.url(forResource: "Export Stickers", withExtension: "jsx") {
                        Button("Show Export Script in Finder") { NSWorkspace.shared.activateFileViewerSelecting([script]) }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onChange(of: undoManager, initial: true) { editor.undoManager = undoManager }
    }

    private func libraryPanel(_ library: Library) -> some View {
        let results = editor.artwork(sortedBy: sortOrder)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Library").font(.title3.bold())
                Text("\(results.count)").font(.callout).monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                Button("Open Folder", systemImage: "folder", action: editor.chooseFolder)
                    .labelStyle(.iconOnly).help("Choose a library folder")
            }
            .padding(.top, 16)
            HStack {
                Text("Category").foregroundStyle(.secondary)
                Spacer()
                Picker("Category", selection: $editor.category) {
                    Text("All stickers").tag("")
                    Divider()
                    ForEach(library.categories, id: \.self) { category in
                        Text(category).tag(category)
                    }
                }.labelsHidden()
            }
            HStack {
                Text("Sort by").foregroundStyle(.secondary)
                Spacer()
                Picker("Sort by", selection: $sortOrder) {
                    ForEach(LibrarySort.allCases, id: \.self) { order in
                        Text(order.rawValue).tag(order)
                    }
                }.labelsHidden()
            }
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search stickers", text: $editor.search).textFieldStyle(.plain)
                if !editor.search.isEmpty {
                    Button("Clear", systemImage: "xmark.circle.fill") { editor.search = "" }
                        .buttonStyle(.plain).labelStyle(.iconOnly).foregroundStyle(.secondary)
                }
            }
            .padding(8).background(.quaternary, in: RoundedRectangle(cornerRadius: 9))
            ScrollView {
                LazyVGrid(columns: [.init(.flexible()), .init(.flexible())], spacing: 14) {
                    ForEach(results) { art in
                        Button { editor.add(art) } label: {
                            VStack(spacing: 6) {
                                Image(nsImage: library.thumbnail(art))
                                    .resizable().scaledToFit().frame(width: 78, height: 78)
                                    .rotationEffect(.degrees(art.angle))
                                    .frame(maxWidth: .infinity).frame(height: 90)
                                    .background(.white, in: RoundedRectangle(cornerRadius: 8))
                                    .overlay(RoundedRectangle(cornerRadius: 8)
                                        .strokeBorder(editor.selected?.file == art.file ? Color.accentColor : .secondary.opacity(0.2),
                                                      lineWidth: editor.selected?.file == art.file ? 3 : 1))
                                Text(art.name).lineLimit(2, reservesSpace: true).font(.caption)
                                    .multilineTextAlignment(.center).truncationMode(.middle)
                            }.contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).help("Add \(art.name) · Right-click to rename")
                        .contextMenu {
                            Button("Rename…", systemImage: "pencil") { editor.renaming = art }
                                .disabled(editor.packing != nil)
                        }
                    }
                }
                if results.isEmpty {
                    Text(library.catalog.isEmpty ? "Add PNGs to start your library." : "No matching stickers")
                        .foregroundStyle(.secondary).padding(.vertical, 18)
                }
            }
            .id(sortOrder)
            Button(action: editor.importPNGs) {
                Label("Add PNGs…", systemImage: "plus").frame(maxWidth: .infinity)
            }.controlSize(.large).padding(.bottom, 14)
        }
        .padding(.horizontal, 14)
    }
}

private struct RenameSticker: View {
    @ObservedObject var editor: Editor
    let art: Artwork
    let thumbnail: NSImage
    @State private var name = ""
    @State private var error: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(nsImage: thumbnail).resizable().scaledToFit()
                    .frame(width: 48, height: 48).rotationEffect(.degrees(art.angle))
                    .padding(5).background(.white, in: RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 5) {
                    Text("Rename Sticker").font(.title3.bold())
                    Text(art.category).foregroundStyle(.secondary)
                }
            }
            TextField("Sticker name", text: $name).focused($focused)
                .controlSize(.large).onChange(of: name) { error = nil }
            if let error {
                Text(error).foregroundStyle(.red)
            } else {
                Text("This also renames the PNG file and updates every copy on your sheet.")
                    .foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Cancel") { editor.renaming = nil }.keyboardShortcut(.cancelAction)
                Button("Rename") {
                    do {
                        try editor.rename(art, to: name)
                        editor.renaming = nil
                    } catch { self.error = error.localizedDescription }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || name == art.name)
            }
        }
        .padding(22).frame(width: 390)
        .onAppear { name = art.name; focused = true }
    }
}

struct Inspector: View {
    @ObservedObject var editor: Editor
    let library: Library

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let item = editor.selected, let art = library.artwork.first(where: { $0.file == item.file }) {
                HStack {
                    Button("Back", systemImage: "chevron.left") { editor.selection = nil }
                        .labelStyle(.iconOnly).buttonStyle(.borderless).help("Show all stickers on the sheet")
                    Text(art.name).font(.headline).lineLimit(2)
                    Spacer()
                    if let entry = library.catalogEntry(for: art) {
                        Button("Rename Sticker…", systemImage: "pencil") { editor.renaming = entry }
                            .labelStyle(.iconOnly).buttonStyle(.borderless).help("Rename this sticker in the library")
                            .disabled(editor.packing != nil)
                    }
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        let squareAngle = item.angle.truncatingRemainder(dividingBy: 90) == 0
                        Text(squareAngle ? "Finished size" : "Rotated bounds").font(.headline)
                        HStack {
                            NumberField("Width (in)", item.bounds.width / pixelsPerInch) { value in
                                editor.edit { $0.setInches(value, horizontal: true) }
                            }
                            Image(systemName: "link").foregroundStyle(.secondary).padding(.top, 18)
                            NumberField("Height (in)", item.bounds.height / pixelsPerInch) { value in
                                editor.edit { $0.setInches(value, horizontal: false) }
                            }
                        }
                        Text(squareAngle ? "Includes the black cut line" : "Size of the rotated selection box")
                            .foregroundStyle(.secondary)
                        HStack {
                            NumberField("Rotation (°)", item.angle) { value in
                                editor.edit { $0.angle = value.truncatingRemainder(dividingBy: 360) }
                            }
                            Button("Rotate left", systemImage: "rotate.left") { rotate(-90) }
                                .help("Rotate left 90°").labelStyle(.iconOnly).padding(.top, 18)
                            Button("Rotate right", systemImage: "rotate.right") { rotate(90) }
                                .help("Rotate right 90°").labelStyle(.iconOnly).padding(.top, 18)
                        }
                        let ppi = min(art.width / item.artworkWidth, art.height / item.artworkHeight) * pixelsPerInch
                        if ppi < 299.5 {
                            Label("\(Int(ppi)) ppi · May print soft", systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.orange)
                        } else {
                            Label("\(Int(ppi)) ppi at this size", systemImage: "checkmark.circle")
                                .foregroundStyle(.secondary)
                        }
                        Divider()
                        HStack {
                            Button(action: editor.duplicate) { Label("Duplicate", systemImage: "plus.square.on.square") }
                            Spacer()
                            Button("Remove", systemImage: "trash", role: .destructive, action: editor.remove)
                                .labelStyle(.iconOnly).help("Remove from this sheet")
                        }
                        Button { editor.arrange(fill: true) } label: {
                            Label("Fill with Copies", systemImage: "square.grid.3x3").frame(maxWidth: .infinity)
                        }
                        .controlSize(.large).disabled(editor.packing != nil)
                        .help("Rearrange this sheet to fit more copies of the selected sticker at its current size")
                        Text("Drag a corner to resize. Nudge with the arrow keys or hold Shift for larger steps.")
                            .foregroundStyle(.secondary).lineSpacing(2)
                    }.padding(4)
                }.id(item.id)
            } else {
                HStack {
                    Text("On this sheet").font(.title3.bold())
                    Spacer()
                    Text("\(editor.items.count)").foregroundStyle(.secondary)
                }
                if editor.items.isEmpty {
                    Text("Click a sticker in the library to add it to the sheet.").foregroundStyle(.secondary)
                    Spacer()
                } else {
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            ForEach(editor.items.reversed()) { item in
                                if let art = library.artwork.first(where: { $0.file == item.file }) {
                                    Button { editor.selection = item.id } label: {
                                        HStack(spacing: 10) {
                                            Image(nsImage: library.thumbnail(art)).resizable().scaledToFit()
                                                .padding(3).frame(width: 38, height: 38).rotationEffect(.degrees(item.angle))
                                                .background(.white, in: RoundedRectangle(cornerRadius: 6))
                                            VStack(alignment: .leading, spacing: 3) {
                                                Text(art.name).lineLimit(1).fontWeight(.medium)
                                                Text(String(format: "%.2f × %.2f in", item.bounds.width / pixelsPerInch,
                                                            item.bounds.height / pixelsPerInch))
                                                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                                            }
                                            Spacer()
                                        }.contentShape(Rectangle())
                                    }.buttonStyle(.plain)
                                }
                            }
                        }.padding(.trailing, 10)
                    }
                }
            }
            Divider()
            Label("Print setup", systemImage: "printer").font(.headline)
            VStack(spacing: 7) {
                setting("Paper", "US Letter")
                setting("Print area", "8 × 10.35 in")
                setting("Scale", "100%")
            }
            Text("Choose paper stock and color in Print. Use the PDF menu to save a copy.")
                .foregroundStyle(.secondary).lineSpacing(2)
            Divider()
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable().frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 4) {
                    Link("Jonathan Siderman", destination: URL(string: "https://siderman.dev")!)
                        .fontWeight(.semibold)
                    HStack(spacing: 3) {
                        Text("Made for").foregroundStyle(.secondary)
                        Link("Printing Monster", destination: URL(string: "https://printing-monster.com/")!)
                    }.font(.caption)
                }
            }
        }
        .font(.callout).monospacedDigit().frame(maxWidth: .infinity, alignment: .leading).padding(16)
    }

    private func setting(_ name: String, _ value: String) -> some View {
        HStack {
            Text(name).foregroundStyle(.secondary)
            Spacer()
            Text(value)
        }
    }

    private func rotate(_ amount: CGFloat) {
        NSApp.keyWindow?.makeFirstResponder(nil)
        editor.edit { $0.angle = ($0.angle + amount).truncatingRemainder(dividingBy: 360) }
    }
}

struct NumberField: View {
    let title: String
    let value: CGFloat
    let submit: (CGFloat) -> Void

    init(_ title: String, _ value: CGFloat, submit: @escaping (CGFloat) -> Void) {
        self.title = title
        self.value = value
        self.submit = submit
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).foregroundStyle(.secondary)
            MeasurementField(value: value, submit: submit).frame(height: 26)
        }
    }
}

// Finish editing synchronously before canvas selection or printing changes.
private struct MeasurementField: NSViewRepresentable {
    let value: CGFloat
    let submit: (CGFloat) -> Void

    final class Field: NSTextField {
        var original = ""
        var submit: ((CGFloat) -> Void)?
        override func textDidEndEditing(_ notification: Notification) {
            let text = stringValue
            super.textDidEndEditing(notification)
            guard original != text else { return }
            if let number = try? Double(text, format: .number), number.isFinite {
                submit?(number)
            } else {
                stringValue = original
            }
        }
    }

    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.bezelStyle = .roundedBezel
        field.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        field.submit = submit
        let formatted = Double(value).formatted(.number.precision(.fractionLength(0...3)))
        guard field.currentEditor() == nil || field.original != formatted else { return }
        field.original = formatted
        field.stringValue = field.original
    }
}
