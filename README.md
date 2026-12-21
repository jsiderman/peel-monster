# Peel Monster

**Turn transparent PNGs into a printable sticker sheet on your Mac.** Set finished sizes in inches, arrange the stickers by hand or let the app rotate them into place, then print or save a PDF. Everything runs locally.

![Peel Monster with seven sample stickers on a Letter sheet, the library on the left and finished sizes on the right](Docs/workspace.png)

I built this for [Printing Monster](https://printing-monster.com/). I kept opening the same Photoshop file to resize a handful of stickers, move them around and print. The fiddly part was finding room for one more sticker without letting two black cut lines touch.

## Run it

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
4. Choose **Print → PDF → Save as PDF** to check the layout without using paper. To get the starter layout back, open the **…** menu and choose **Restore Original Layout**.

![Six upright UFO stickers on a grid and eight rotated copies of the same size on the same paper](Docs/packing.png)

## Use your own designs

- **Add PNGs** copies artwork into the current library. Use transparent backgrounds and leave off the white border and cut line. An opaque background makes a rectangular sticker.
- Select a sticker to enter its size, rotate it or duplicate it with **⌘D**. Drag a corner to resize. Nudge with the arrow keys or hold Shift for larger steps. At an angle, the inspector measures the rotated selection box.
- **Auto Arrange** tries different rotations and orders while preserving each sticker’s size. If the whole batch won't fit, you can review the proposed sheet and choose whether to leave anything off. **⌘Z** undoes changes.
- **Fill with Copies** rearranges the sheet and tries to fit more copies of the selected design. Results depend on the shapes and sizes. The search can miss a tighter layout.

### Files and privacy

The default library lives in `~/Library/Application Support/Peel Monster/Library/`. Choose **… → Show Library in Finder** to see the files. A library can contain loose PNGs and one level of category folders. New imports go into **Imports** when you’re viewing all stickers.

**File → Open Library** uses a folder in place. The app saves the layout there as `Working Sheet.stickers`. Renaming a sticker also renames its PNG. Use a copy if you want to keep originals untouched. **File → Open Default Library** switches back. No artwork is uploaded.

### Printing and cutting

Use portrait **US Letter** at **100%**. Choose stock, feed and color settings in the macOS print dialog. The app renders 2,550 × 3,300 sRGB pixels into an 8 × 10.35 inch area centered on the page. Printers with wider margins may clip the edges. Try a plain-paper proof and measure a sticker before using special stock.

The finished size includes a white border of about **⅛ inch** and a black cut line of about **0.24 mm**. The app draws them at the final size, so they stay 40 and 3 print pixels wide as you resize the design. The black line is printed for an optical cutter. Peel Monster produces a raster sheet, with no vector paths or machine-specific registration marks. Check your cutter’s requirements. A warning before printing flags overlapping stickers or artwork outside the print area.

### Coming from Photoshop?

The optional [export script](Export%20Stickers.jsx) is for 2,550 × 3,300 pixel, 8-bit RGB documents with one sticker per layer and existing borders. In Photoshop, open a copy and run **File → Scripts → Browse**. Choose the script and an output location, then open the new folder in Peel Monster. The export includes hidden layers in the library and uses visible layers for the initial sheet.

Peel Monster tries to separate the outer black line and adjoining white border from the artwork in memory. It preserves the longer side and rotation of each sticker. The shorter side can change to keep the art proportional, so check the spacing on older sheets. If the margin can’t be separated, the app keeps the existing silhouette and replaces only the black line. Use an original transparent PNG if white details in your design blend into the border.

## Under the hood

SwiftUI handles the library and inspector. An AppKit canvas and the print view share the same placement geometry. Core Graphics builds the border from the distance to visible pixels and traces the exterior, so resizing preserves the line width and enclosed holes stay uncut.

The [packing algorithm](Sources/Packing.swift) approximates silhouettes in horizontal strips. That lets two transparent corners overlap. A [second check](Sources/Separation.swift) tests the rendered pixels for at least 8 pixels of clearance, about 0.64 mm at print size.

Run `./test.command` to check the starter library, file operations, sizing, packing, cut lines and PDF placement. The tests use temporary folders and never send a print job.

## Credits and license

Built by [Jonathan Siderman](https://siderman.dev/) for [Printing Monster](https://printing-monster.com/).

The code is [MIT licensed](LICENSE). [Artwork and branding](ARTWORK.md) are separate.
