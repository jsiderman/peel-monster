# Peel Monster

**Turn transparent PNGs into a printable sticker sheet on your Mac.** Set finished sizes in inches, arrange the stickers by hand or let the app rotate them into place, then print or save a PDF. Everything runs locally.

Designed for **US Letter** paper and cutters that scan a printed black outline. The PDF contains a raster image. Check whether your cutter needs vector paths or its own registration marks before printing.

![Peel Monster with seven sample stickers on a Letter sheet, the library on the left and finished sizes on the right](Docs/peel-monster-mac.png)

I built this for [Printing Monster](https://printing-monster.com/). I kept opening the same Photoshop file to resize a handful of stickers, move them around and print. The fiddly part was finding room for one more sticker without letting two black cut lines touch.

## Build and run

Peel Monster is currently available as source code. A signed and notarized Mac download is planned. For now, [download the source ZIP](https://github.com/jsiderman/peel-monster/archive/refs/heads/main.zip) and unzip it, or clone this repository.

You’ll need macOS 14 or newer and Apple’s Command Line Tools or Xcode. If you need the tools, run `xcode-select --install` first. From the project folder in Terminal, run

```sh
./build.command
open "Peel Monster.app"
```

The script compiles for your Mac and signs the local build ad hoc. There are no third-party packages, accounts or subscription requirements. Photoshop is optional.

## Try it in a minute

1. The app opens with seven samples. Choose **File → Clear Sheet** to start fresh. This keeps the library intact.
2. Click **Cosmic Pickup** in the library. A fresh copy is 3 inches tall, including the border and black cut line.
3. Click **Fill with Copies**. On this example sheet the app fits eight UFOs. A regular grid holds six.
4. Choose **Export PDF** (⇧⌘E) for a one-page proof without using paper. To get the starter layout back, open the **…** menu in the toolbar and choose **Restore Original Layout**.

![Six upright UFO stickers on a grid and eight rotated copies of the same size on the same paper](Docs/six-vs-eight.png)

## Use your own designs

- **Add PNGs** copies artwork into the current library. Use transparent backgrounds and leave off the white border and cut line. An opaque background makes a rectangular sticker.
- Select a sticker to enter its size, rotate it or duplicate it with **⌘D**. Enter measurements as decimals using your Mac’s decimal separator. For 2½ inches, enter `2.5` or `2,5` depending on your region.
- Drag a corner to resize. Nudge with the arrow keys or hold Shift for larger steps. At an angle, the inspector measures the rotated selection box.
- **Auto Arrange** tries different rotations and orders while preserving each sticker’s size. If the whole batch won't fit, you can review the proposed sheet and choose whether to leave anything off. **⌘Z** undoes changes.
- **Fill with Copies** rearranges the sheet and tries to fit more copies of the selected design. Results depend on the shapes and sizes. The search can miss a tighter layout.

### Organize the library

- Click the folder with a **+** to create a category. With a category selected, use **…** beside **Library** to rename it. Named categories are folders in Finder.
- Right-click a thumbnail to **Move to Category**, **Rename**, star a favorite or reveal its file. Choose **Unfiled** to move a PNG back to the top level. Moves and renames update every copy on the sheet. Press **⌘Z** to undo.
- Press **⌘F** to search. Combine a category with **Favorites** or **On sheet** to narrow the results. The arrows beside the category menu sort by name or date added.

### Adjust the white border

Select a sticker. Drag the **White border** slider or type a width in inches from **0 to ¼**. The readout shows the equivalent in millimeters. Use the **…** beside **White border** for common widths or **Use for New Stickers**. The original setting is about ⅛ inch.

The longer finished side stays fixed. The artwork scales proportionally, so the shorter side may change. The black cut line stays three print pixels wide, about 0.24 mm, even at zero white border. Each copy can have a different border. **Apply to Sheet** sets all adjustable stickers to the selected width in one undoable step.

### Files and privacy

The default library lives in `~/Library/Application Support/Peel Monster/Library/`. Choose **Library → … → Show Library in Finder** to see the files. A library can contain loose PNGs and one level of category folders. New imports go into **Imports** when viewing **All categories**. Favorites are saved per library on this Mac. The default white border applies to new stickers across your libraries.

**File → Open Library** uses a writable folder in place. The app saves the layout there as `Working Sheet.stickers`. Moving a sticker moves its PNG. Renaming a category renames the entire folder, including any other files in it. Use a copy if you want to keep originals untouched. **File → Open Default Library** switches back. No artwork is uploaded.

### Printing and cutting

Use portrait **US Letter** at **100%**. Choose stock, feed and color settings in the macOS print dialog. The app renders 2,550 × 3,300 sRGB pixels into an 8 × 10.35 inch area centered on the page. Printers with wider margins may clip the edges. Try a plain-paper proof and measure a sticker before using special stock.

The status below the page checks the actual outlines. Click **Check spacing** to step through stickers that are less than 0.025 inch apart or extend off the sheet. Print and PDF export both run this check again.

A zero-width white border puts the black line directly against the design, which can make it harder for a scanner to distinguish.

### Coming from Photoshop?

The optional [export script](Export%20Stickers.jsx) is for 2,550 × 3,300 pixel, 8-bit RGB documents with one sticker per layer and existing borders. In Peel Monster, choose **Help → Show Photoshop Export Script in Finder**. In Photoshop, open a copy of the document and run **File → Scripts → Browse**. Choose the script and an output location, then open the new folder in Peel Monster. The export includes hidden layers in the library and uses visible layers for the initial sheet.

Peel Monster tries to separate the outer black line and adjoining white border from the artwork in memory. It preserves the longer side and rotation of each sticker. The shorter side can change to keep the art proportional, so check the spacing on older sheets. If the margin can’t be separated, the app keeps the existing silhouette and replaces only the black line. Use an original transparent PNG if white details in your design blend into the border.

## Under the hood

SwiftUI handles the library and inspector. An AppKit canvas and the print view share the same placement geometry. Core Graphics builds the border from the distance to visible pixels and traces the exterior, so resizing preserves the line width and enclosed holes stay uncut.

The [packing algorithm](Sources/Packing.swift) approximates silhouettes in horizontal strips. That lets two transparent corners overlap. A [second check](Sources/Separation.swift) tests the rendered pixels for at least 8 pixels of clearance, about 0.64 mm at print size.

Run `./test.command` to check categories, favorites, undo, saved sheets, border widths, packing, cut lines and PDF placement. The tests use temporary folders and never send a print job.

## Credits and license

Built by [Jonathan Siderman](https://siderman.dev/) for [Printing Monster](https://printing-monster.com/).

The code is [MIT licensed](LICENSE). [Artwork and branding](ARTWORK.md) are separate.
