import AppKit

/// Draws labels as a PDF, one page each, at their real size.
enum Renderer {
    /// Fonts and drawing contexts are shared, so one label is drawn at a time.
    private static let turn = NSLock()

    static func pdf(_ labels: [Label]) throws -> Data {
        turn.lock()
        defer { turn.unlock() }
        let data = NSMutableData()
        guard let first = labels.first, let consumer = CGDataConsumer(data: data) else { throw LabelError(message: "There is nothing to print.") }
        var box = CGRect(origin: .zero, size: first.size)
        guard let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { throw LabelError(message: "The label could not be drawn.") }
        for label in labels {
            ctx.beginPDFPage(nil)
            try draw(label, in: ctx)
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return data as Data
    }

    static func png(_ label: Label) throws -> Data {
        turn.lock()
        defer { turn.unlock() }
        let scale = 96.0 / 72
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(label.size.width * scale), pixelsHigh: Int(label.size.height * scale),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let ctx = NSGraphicsContext(bitmapImageRep: rep)?.cgContext else { throw LabelError(message: "The label could not be drawn.") }
        ctx.setFillColor(.white)
        ctx.fill(CGRect(x: 0, y: 0, width: rep.pixelsWide, height: rep.pixelsHigh))
        ctx.scaleBy(x: scale, y: scale)
        try draw(label, in: ctx)
        guard let png = rep.representation(using: .png, properties: [:]) else { throw LabelError(message: "The label could not be drawn.") }
        return png
    }

    private static func draw(_ label: Label, in ctx: CGContext) throws {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        // From here on, positions count down from the top left, like the label's.
        ctx.translateBy(x: 0, y: label.size.height)
        ctx.scaleBy(x: 1, y: -1)
        let before = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        defer { NSGraphicsContext.current = before }
        for object in label.objects {
            ctx.saveGState()
            defer { ctx.restoreGState() }
            ctx.translateBy(x: object.box.midX, y: object.box.midY)
            ctx.rotate(by: object.degrees * .pi / 180)
            let sideways = object.degrees.truncatingRemainder(dividingBy: 180) != 0
            let w = sideways ? object.box.height : object.box.width, h = sideways ? object.box.width : object.box.height
            let box = CGRect(x: -w / 2, y: -h / 2, width: w, height: h)
            ctx.setFillColor(.black)
            ctx.setStrokeColor(.black)
            switch object.content {
            case .text(let runs, let h, let v, let fit, let stacked): draw(runs, h, v, fit, stacked, in: box)
            case .barcode(let type, let text, let size, let caption, let captionSize, let h):
                if text.isEmpty { continue }
                let modules = try Barcode.modules(type: type, text: text)
                try draw(modules, name: object.name, text: text, size: size, caption: caption, captionSize: captionSize, h, in: box, ctx)
            case .image(let base64, let stretch):
                if base64.isEmpty { continue }
                guard let data = Data(base64Encoded: base64, options: .ignoreUnknownCharacters), let image = NSImage(data: data),
                      image.size.width > 0, image.size.height > 0 else { throw LabelError(message: "\(object.name): the picture could not be read.") }
                let scale = min(box.width / image.size.width, box.height / image.size.height)
                let fitted = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                let at = stretch ? box : CGRect(x: -fitted.width / 2, y: -fitted.height / 2, width: fitted.width, height: fitted.height)
                image.draw(in: at, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            case .shape(let kind, let width, let fill):
                try draw(shape: kind, name: object.name, width, fill, in: box, ctx)
            }
        }
    }

    private static func draw(_ runs: [Run], _ h: String, _ v: String, _ fit: Fit, _ stacked: Bool, in box: CGRect) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = h == "Center" ? .center : h == "Right" ? .right : .left
        func styled(_ scale: Double) -> NSAttributedString {
            let all = NSMutableAttributedString()
            for run in runs {
                var traits: NSFontTraitMask = []
                if run.bold { traits.insert(.boldFontMask) }
                if run.italic { traits.insert(.italicFontMask) }
                let size = max(run.size, 1) * scale
                let fonts = NSFontManager.shared
                let font = fonts.font(withFamily: run.font, traits: traits, weight: 5, size: size)
                    ?? fonts.font(withFamily: "Helvetica", traits: traits, weight: 5, size: size) ?? .systemFont(ofSize: size)
                let text = stacked ? run.text.map(String.init).joined(separator: "\n") : run.text.replacingOccurrences(of: "\r\n", with: "\n")
                all.append(NSAttributedString(string: text, attributes: [
                    .font: font, .paragraphStyle: paragraph, .foregroundColor: NSColor(white: run.gray, alpha: 1),
                    .underlineStyle: run.underline ? NSUnderlineStyle.single.rawValue : 0]))
            }
            return all
        }
        func size(_ text: NSAttributedString) -> CGSize {
            text.boundingRect(with: CGSize(width: fit == .wrap ? box.width : 100_000, height: 100_000), options: .usesLineFragmentOrigin).size
        }
        func fits(_ scale: Double) -> Bool {
            let s = size(styled(scale))
            return s.width <= box.width && s.height <= box.height
        }
        guard !runs.allSatisfy({ $0.text.isEmpty }), box.width > 0, box.height > 0 else { return }
        // Text that is too big always shrinks, whatever the label says:
        // otherwise part of it would be missing.
        var scale = 1.0
        if fit == .fill || !fits(1) {
            var low = 0.0, high = fit == .fill ? 100.0 : 1.0
            for _ in 0..<24 { let mid = (low + high) / 2; if fits(mid) { low = mid } else { high = mid } }
            scale = low
        }
        let text = styled(scale), height = size(text).height
        let y = v == "Middle" || v == "Center" ? box.midY - height / 2 : v == "Bottom" ? box.maxY - height : box.minY
        // A hair wider, so rounding can't push the last word to a new line.
        text.draw(with: CGRect(x: box.minX - 0.5, y: y, width: box.width + 1, height: height + 1), options: .usesLineFragmentOrigin)
    }

    private static let dot = 72.0 / 300

    private static func draw(_ rows: [[Bool]], name: String, text: String, size: String, caption: String, captionSize: Double,
                             _ h: String, in box: CGRect, _ ctx: CGContext) throws {
        let flat = rows.count == 1
        let line = flat && (caption == "Bottom" || caption == "Top") ? captionSize * 1.25 : 0
        let room = CGRect(x: box.minX, y: box.minY + (caption == "Top" ? line : 0), width: box.width, height: box.height - line)
        // Whole printer dots, so every bar comes out exactly as wide as it should.
        var dots = Int(room.width / Double(rows[0].count) / dot + 0.001)
        if !flat { dots = min(dots, Int(room.height / Double(rows.count) / dot + 0.001)) }
        if flat, let most = ["Small": 3, "Medium": 6][size] { dots = min(dots, most) }
        guard dots >= 2, room.height > 0 else { throw LabelError(message: "\(name): the barcode doesn't fit in its space.") }
        let module = Double(dots) * dot, width = module * Double(rows[0].count)
        let x = h == "Left" ? room.minX : h == "Right" ? room.maxX - width : room.midX - width / 2
        let barHeight = flat ? room.height : module
        let y = flat ? room.minY : room.midY - module * Double(rows.count) / 2
        for (r, row) in rows.enumerated() {
            var i = 0
            while i < row.count {
                let start = i
                while i < row.count, row[i] == row[start] { i += 1 }
                if row[start] {
                    ctx.fill(CGRect(x: x + Double(start) * module, y: y + Double(r) * module, width: Double(i - start) * module, height: barHeight))
                }
            }
        }
        if line > 0 {
            draw([Run(text: text, size: captionSize)], h == "Left" || h == "Right" ? h : "Center", "Middle", .shrink, false,
                 in: CGRect(x: box.minX, y: caption == "Top" ? box.minY : box.maxY - line, width: box.width, height: line))
        }
    }

    private static func draw(shape kind: String, name: String, _ width: Double, _ fill: Double?, in box: CGRect, _ ctx: CGContext) throws {
        let inner = box.insetBy(dx: min(width, box.width) / 2, dy: min(width, box.height) / 2)
        let path: CGPath
        switch kind {
        case "HorizontalLine", "Line": return ctx.fill(CGRect(x: box.minX, y: -width / 2, width: box.width, height: width))
        case "VerticalLine": return ctx.fill(CGRect(x: -width / 2, y: box.minY, width: width, height: box.height))
        case "Rectangle": path = CGPath(rect: inner, transform: nil)
        case "RoundRectangle", "RoundedRectangle":
            let r = min(inner.width, inner.height) / 4
            path = CGPath(roundedRect: inner, cornerWidth: r, cornerHeight: r, transform: nil)
        case "Ellipse", "Circle": path = CGPath(ellipseIn: inner, transform: nil)
        default: throw LabelError(message: "\(name): the shape \(kind) is not supported.")
        }
        ctx.setLineWidth(width)
        ctx.addPath(path)
        if let fill { ctx.setFillColor(CGColor(gray: fill, alpha: 1)) }
        ctx.drawPath(using: fill != nil ? .fillStroke : .stroke)
    }
}
