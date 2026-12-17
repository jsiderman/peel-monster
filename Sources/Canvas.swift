import SwiftUI

struct SheetCanvas: NSViewRepresentable {
    @ObservedObject var editor: Editor
    func makeNSView(context: Context) -> PaperView { PaperView(editor) }
    func updateNSView(_ view: PaperView, context: Context) { view.needsDisplay = true }
}

final class PaperView: NSView {
    private let editor: Editor
    private var start = CGPoint.zero
    private var before = [Placement]()
    private var corner: CGPoint?
    private var scale: CGFloat { bounds.width / letter.width }
    private var toPage: CGAffineTransform {
        CGAffineTransform(scaleX: scale, y: scale)
            .translatedBy(x: printArea.minX, y: printArea.minY)
            .scaledBy(x: printArea.width / sheet.width, y: printArea.height / sheet.height)
    }

    init(_ editor: Editor) {
        self.editor = editor
        super.init(frame: letter)
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    private func corners(_ item: Placement) -> [CGPoint] {
        [CGPoint.zero, CGPoint(x: item.width, y: 0), CGPoint(x: item.width, y: item.height),
         CGPoint(x: 0, y: item.height)].map { $0.applying(item.transform) }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        NSColor.white.setFill()
        bounds.fill()
        context.saveGState()
        context.concatenate(toPage)
        context.clip(to: sheet)
        context.interpolationQuality = .high
        for item in editor.items {
            if let image = editor.library?.sticker(item) { item.draw(image, in: context) }
        }
        context.restoreGState()

        context.setStrokeColor(NSColor(white: 0.5, alpha: 0.48).cgColor)
        context.setLineDash(phase: 0, lengths: [4, 4])
        context.stroke(sheet.applying(toPage))
        guard let item = editor.selected else { return }
        context.setLineDash(phase: 0, lengths: [])
        context.setLineWidth(1.5)
        context.setStrokeColor(NSColor.controlAccentColor.cgColor)
        let points = corners(item).map { $0.applying(toPage) }
        context.addLines(between: points)
        context.closePath()
        context.strokePath()
        context.setFillColor(NSColor.white.cgColor)
        for point in points {
            let handle = CGRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8)
            context.fill(handle)
            context.stroke(handle)
        }
    }

    private func position(_ event: NSEvent) -> CGPoint {
        convert(event.locationInWindow, from: nil).applying(toPage.inverted())
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        start = position(event)
        before = editor.items
        corner = nil
        if let selected = editor.selected {
            corner = corners(selected).first { hypot($0.x - start.x, $0.y - start.y) * toPage.a < 10 }
            if corner != nil { return }
        }
        editor.selection = before.last { item in
            guard item.bounds.contains(start), let image = editor.library?.sticker(item) else { return false }
            return item.contains(start, in: image)
        }?.id
    }

    override func mouseDragged(with event: NSEvent) {
        guard let index = before.firstIndex(where: { $0.id == editor.selection }) else { return }
        let point = position(event)
        var item = before[index]
        if let corner {
            // Project the drag onto the diagonal, keeping the opposite corner fixed.
            let local = corner.applying(item.transform.inverted())
            let diagonal = CGSize(width: local.x < item.width / 2 ? -item.artworkWidth : item.artworkWidth,
                                  height: local.y < item.height / 2 ? -item.artworkHeight : item.artworkHeight)
                .applying(item.transform)
            let dx = diagonal.width, dy = diagonal.height
            let delta = ((point.x - start.x) * dx + (point.y - start.y) * dy) / (dx * dx + dy * dy)
            let factor = min(item.maximumScale, max(2 / min(item.artworkWidth, item.artworkHeight), 1 + delta))
            item.resize(by: factor)
            item.x += dx * (factor - 1) / 2
            item.y += dy * (factor - 1) / 2
        } else {
            item.x += point.x - start.x
            item.y += point.y - start.y
        }
        item.keepInside()
        editor.items[index] = item
    }

    override func mouseUp(with event: NSEvent) {
        editor.commit(from: before)
        before.removeAll()
    }

    override func keyDown(with event: NSEvent) {
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        switch event.keyCode {
        case 123: editor.edit { $0.x -= step }
        case 124: editor.edit { $0.x += step }
        case 125: editor.edit { $0.y += step }
        case 126: editor.edit { $0.y -= step }
        case 51, 117: editor.remove()
        case 53: editor.selection = nil
        default: super.keyDown(with: event)
        }
    }
}
