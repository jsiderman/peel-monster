#target photoshop

// File > Scripts > Browse... with the print sheet open. One artwork layer per sticker.
(function () {
    if (!app.documents.length) return alert("Open your print sheet first.");
    var source = app.activeDocument;
    var entries = [], currentName = "";
    var oldUnits = app.preferences.rulerUnits, oldDialogs = app.displayDialogs;
    try {
        app.preferences.rulerUnits = Units.PIXELS;
        var width = source.width.value, height = source.height.value;
        if (width != 2550 || height != 3300 || source.mode != DocumentMode.RGB ||
            source.bitsPerChannel != BitsPerChannelType.EIGHT) {
            return alert("Open the 2550 x 3300 pixel RGB/8 print sheet first.");
        }
        var parent = Folder.selectDialog("Choose where to create a new Peel Monster folder");
        if (!parent) return;
        var folder = new Folder(parent.fullName + "/Peel Monster");
        for (var n = 2; folder.exists; n++) folder = new Folder(parent.fullName + "/Peel Monster " + n);
        if (!folder.create()) return alert("Could not create " + folder.fsName);

        app.displayDialogs = DialogModes.NO;
        walk(source, true, null);
        if (!entries.length) return alert("No sticker artwork found.");
        currentName = "Sheet.json";
        var manifest = new File(folder.fullName + "/Sheet.json");
        manifest.encoding = "UTF-8";
        if (!manifest.open("w")) throw Error(manifest.error);
        var written = manifest.write("[\n" + entries.join(",\n") + "\n]\n");
        if (!manifest.close() || !written) throw Error("Could not write the sheet.");
        alert("Exported " + entries.length + " stickers. Choose this folder in Peel Monster.\n\n" + folder.fsName);
    } catch (e) {
        alert("Export stopped at " + currentName + ".\n" + e.message + (folder ? "\n\nPartial export in " + folder.fsName : ""));
    } finally {
        app.preferences.rulerUnits = oldUnits;
        app.displayDialogs = oldDialogs;
        app.activeDocument = source;
    }

    function walk(group, parentVisible, groupStyle) {
        // Photoshop lists the frontmost layer first. Keep groups in stacking order.
        for (var i = group.layers.length - 1; i >= 0; i--) {
            var layer = group.layers[i], visible = parentVisible && layer.visible;
            if (layer.typename == "LayerSet") {
                walk(layer, visible, effectsOf(layer) || groupStyle);
            } else if (!layer.isBackgroundLayer && layer.name != "Background" &&
                (layer.kind == LayerKind.SMARTOBJECT || layer.kind == LayerKind.NORMAL ||
                 layer.kind == LayerKind.TEXT || layer.kind == LayerKind.SOLIDFILL ||
                 layer.kind == LayerKind.GRADIENTFILL || layer.kind == LayerKind.PATTERNFILL)) {
                currentName = layer.name;
                exportLayer(layer, visible, groupStyle);
            }
        }
    }

    // The PSD's parent group adds the thin black line outside each white border.
    function effectsOf(layer) {
        var ref = new ActionReference(), fx = stringIDToTypeID("layerEffects");
        ref.putIdentifier(stringIDToTypeID("layer"), layer.id);
        var desc = executeActionGet(ref);
        return desc.hasKey(fx) ? desc.getObjectValue(fx) : null;
    }

    function applyEffects(style) {
        var ref = new ActionReference(), desc = new ActionDescriptor(), fx = stringIDToTypeID("layerEffects");
        ref.putProperty(charIDToTypeID("Prpr"), fx);
        ref.putEnumerated(charIDToTypeID("Lyr "), charIDToTypeID("Ordn"), charIDToTypeID("Trgt"));
        desc.putReference(charIDToTypeID("null"), ref);
        desc.putObject(charIDToTypeID("T   "), fx, style);
        executeAction(charIDToTypeID("setd"), desc, DialogModes.NO);
    }

    function exportLayer(layer, visible, groupStyle) {
        // Start at the exact source size so Photoshop retains the layer's location.
        var scratch = app.documents.add(source.width, source.height, source.resolution, "Sticker",
            NewDocumentMode.RGB, DocumentFill.TRANSPARENT, 1, BitsPerChannelType.EIGHT, "sRGB IEC61966-2.1");
        try {
            app.activeDocument = source;
            layer.duplicate(scratch, ElementPlacement.PLACEATBEGINNING);
            app.activeDocument = scratch;
            var copy = scratch.layers[0];
            copy.visible = true;
            var bounds = copy.bounds;
            // Extend both sides equally to include artwork hanging off the sheet.
            var dx = 16 + Math.ceil(Math.max(0, -bounds[0].value, bounds[2].value - width));
            var dy = 16 + Math.ceil(Math.max(0, -bounds[1].value, bounds[3].value - height));
            scratch.resizeCanvas(width + 2 * dx, height + 2 * dy, AnchorPosition.MIDDLECENTER);
            if (groupStyle) {
                var wrapper = scratch.layerSets.add();
                copy.move(wrapper, ElementPlacement.INSIDE);
                scratch.activeLayer = wrapper;
                applyEffects(groupStyle);
            }
            scratch.mergeVisibleLayers(); // Bake effects into pixels over transparency.
            bounds = scratch.activeLayer.bounds;
            var x = bounds[0].value - dx, y = bounds[1].value - dy;
            if (bounds[2].value <= bounds[0].value || bounds[3].value <= bounds[1].value) return;
            scratch.crop(bounds);
            var file = "Sticker-" + (entries.length + 1) + ".png";
            var options = new PNGSaveOptions();
            options.compression = 6;
            scratch.saveAs(new File(folder.fullName + "/" + file), options, true, Extension.LOWERCASE);
            entries.push('{"file":"' + file + '","name":' + quote(currentName) +
                ',"x":' + x + ',"y":' + y + ',"width":' + scratch.width.value +
                ',"height":' + scratch.height.value + ',"visible":' + visible + '}');
        } finally {
            scratch.close(SaveOptions.DONOTSAVECHANGES);
            app.activeDocument = source;
        }
    }

    // ExtendScript does not always provide JSON.stringify.
    function quote(name) {
        return '"' + name.replace(/["\\\x00-\x1f\x7f-\uffff]/g, function (ch) {
            return "\\u" + ("000" + ch.charCodeAt(0).toString(16)).slice(-4);
        }) + '"';
    }
})();
