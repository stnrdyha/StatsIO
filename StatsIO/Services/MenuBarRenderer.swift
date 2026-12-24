import AppKit

enum MenuBarRenderer {
    static let height: CGFloat = 22
    static let netWidth: CGFloat = 40
    static let sysWidth: CGFloat = 72
    static let powerWidth: CGFloat = 47

    private static let font = NSFont.monospacedDigitSystemFont(ofSize: 9.0, weight: .medium)

    private static let leftAttrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: NSColor.black,
        .paragraphStyle: makeParagraphStyle(alignment: .left)
    ]

    private static let rightAttrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: NSColor.black,
        .paragraphStyle: makeParagraphStyle(alignment: .right)
    ]

    // MARK: - Jaringan (↑ Upload atas / ↓ Download bawah)

    static func networkImage(upload: String, download: String) -> NSImage {
        makeTemplateImage(width: netWidth) {
            drawSymbol("arrow.up", in: CGRect(x: 0.5, y: 2.0, width: 7.5, height: 8.0), pointSize: 8.5)
            drawText(upload, in: CGRect(x: 9, y: 0.5, width: 30, height: 11.5), attrs: rightAttrs)

            drawSymbol("arrow.down", in: CGRect(x: 0.5, y: 12.0, width: 7.5, height: 8.0), pointSize: 8.5)
            drawText(download, in: CGRect(x: 9, y: 10.5, width: 30, height: 11.5), attrs: rightAttrs)
        }
    }

    // MARK: - Sistem (CPU atas / GPU bawah, 3 kolom terkunci)

    static func systemImage(
        cpuPercent: String,
        cpuTemp: String,
        gpuPercent: String,
        gpuTemp: String
    ) -> NSImage {
        makeTemplateImage(width: sysWidth) {
            // Baris atas: CPU
            drawText("CPU", in: CGRect(x: 1, y: 0.5, width: 20, height: 11.5), attrs: leftAttrs)
            drawText(cpuPercent, in: CGRect(x: 21, y: 0.5, width: 26, height: 11.5), attrs: rightAttrs)
            drawText(cpuTemp, in: CGRect(x: 49, y: 0.5, width: 22, height: 11.5), attrs: rightAttrs)

            // Baris bawah: GPU
            drawText("GPU", in: CGRect(x: 1, y: 10.5, width: 20, height: 11.5), attrs: leftAttrs)
            drawText(gpuPercent, in: CGRect(x: 21, y: 10.5, width: 26, height: 11.5), attrs: rightAttrs)
            drawText(gpuTemp, in: CGRect(x: 49, y: 10.5, width: 22, height: 11.5), attrs: rightAttrs)
        }
    }

    // MARK: - Daya (Ikon kiri, % atas / Watt bawah)

    static func powerImage(
        symbolName: String,
        percentText: String,
        wattsText: String
    ) -> NSImage {
        makeTemplateImage(width: powerWidth) {
            drawSymbol(symbolName, in: CGRect(x: 0.5, y: 5.0, width: 11, height: 11.5), pointSize: 11)
            drawText(percentText, in: CGRect(x: 12, y: 0.5, width: 34, height: 11.5), attrs: rightAttrs)
            drawText(wattsText, in: CGRect(x: 12, y: 10.5, width: 34, height: 11.5), attrs: rightAttrs)
        }
    }

    // MARK: - Helper Drawing

    private static func makeParagraphStyle(alignment: NSTextAlignment) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        style.lineBreakMode = .byClipping
        return style
    }

    private static func makeTemplateImage(width: CGFloat, draw: @escaping () -> Void) -> NSImage {
        let size = NSSize(width: width, height: height)
        let image = NSImage(size: size, flipped: true) { _ in
            draw()
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func drawText(_ text: String, in rect: CGRect, attrs: [NSAttributedString.Key: Any]) {
        (text as NSString).draw(in: rect, withAttributes: attrs)
    }

    private static func drawSymbol(_ name: String, in box: CGRect, pointSize: CGFloat) {
        guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return }
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.black]))
        guard let image = base.withSymbolConfiguration(config),
              image.size.width > 0, image.size.height > 0 else { return }

        let scale = min(box.width / image.size.width, box.height / image.size.height)
        let w = image.size.width * scale
        let h = image.size.height * scale
        let target = CGRect(
            x: box.midX - w / 2,
            y: box.midY - h / 2,
            width: w,
            height: h
        )
        image.draw(
            in: target,
            from: .zero,
            operation: .sourceOver,
            fraction: 1.0,
            respectFlipped: true,
            hints: nil
        )
    }
}
