import AppKit

let letter = CGRect(x: 0, y: 0, width: 612, height: 792)

// The editor measures finished sizes against an 8-inch-wide image centered on Letter.
private let fittedWidth: CGFloat = 8 * 72
private let fittedHeight = fittedWidth * letter.height / letter.width
let printArea = CGRect(x: (letter.width - fittedWidth) / 2, y: (letter.height - fittedHeight) / 2,
                       width: fittedWidth, height: fittedHeight)

final class SheetPrintView: NSView {
    private let image: CGImage

    init(image: CGImage) {
        self.image = image
        super.init(frame: letter)
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }

    override func knowsPageRange(_ range: NSRangePointer) -> Bool {
        range.pointee = NSRange(location: 1, length: 1)
        return true
    }

    override func rectForPage(_ page: Int) -> NSRect { bounds }
    override func locationOfPrintRect(_ rect: NSRect) -> NSPoint { .zero }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.translateBy(x: printArea.minX, y: printArea.maxY)
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(origin: .zero, size: printArea.size))
        context.restoreGState()
    }
}

@MainActor
func sheetPDF(_ image: CGImage) throws -> Data {
    let view = SheetPrintView(image: image)
    let data = view.dataWithPDF(inside: view.bounds)
    guard let provider = CGDataProvider(data: data as CFData),
          let pdf = CGPDFDocument(provider), pdf.numberOfPages == 1,
          pdf.page(at: 1)?.getBoxRect(.mediaBox) == letter else {
        throw SheetError("Couldn’t create a US Letter PDF of this sheet.")
    }
    return data
}

@MainActor
func printSheet(_ image: CGImage) {
    let info = NSPrintInfo.shared.copy() as! NSPrintInfo
    info.paperName = NSPrinter.PaperName(rawValue: "na-letter")
    info.orientation = .portrait
    info.scalingFactor = 1
    info.leftMargin = 0
    info.rightMargin = 0
    info.topMargin = 0
    info.bottomMargin = 0
    info.horizontalPagination = .clip
    info.verticalPagination = .clip

    let operation = NSPrintOperation(view: SheetPrintView(image: image), printInfo: info)
    operation.jobTitle = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Sticker sheet"
    operation.printPanel.options.formUnion([.showsPreview, .showsPaperSize])
    operation.printPanel.jobStyleHint = .allPresets
    operation.run()
}
