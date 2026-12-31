import Foundation

/// A problem the website should hear about. A label is never printed with
/// something left out: whatever can't be drawn stops the print.
struct LabelError: Error { let message: String }

struct Run { var text: String; var font = "Helvetica"; var size = 12.0; var bold = false; var italic = false; var underline = false; var gray = 0.0 }

enum Fit { case wrap, shrink, fill }

enum Content {
    case text([Run], h: String, v: String, fit: Fit, stacked: Bool)
    case barcode(type: String, text: String, size: String, caption: String, captionSize: Double, h: String)
    case image(base64: String, stretch: Bool)
    case shape(kind: String, lineWidth: Double, fill: Double?)
}

/// Sizes and positions are in points, measured from the top left.
struct LabelObject { var name: String; var content: Content; var box: CGRect; var degrees: Double }

/// A label file, in either of the two formats DYMO software uses: the older
/// one measures in twips (1/1440 inch), the newer one in inches.
struct Label {
    var size = CGSize.zero
    var objects: [LabelObject] = []

    init(xml: String) throws {
        guard let root = try? XMLDocument(xmlString: xml, options: .nodeLoadExternalEntitiesNever).rootElement() else {
            throw LabelError(message: "The label could not be read.")
        }
        if root.name == "DieCutLabel" { try readOlder(root) }
        else if let label = root.name == "DYMOLabel" ? root : root.first("DYMOLabel") { try readNewer(label) }
        else { throw LabelError(message: "Labels of the type \(root.name ?? "?") are not supported.") }
        guard size.width > 0, size.height > 0, size.width < 2000, size.height < 2000 else {
            throw LabelError(message: "The label has no usable size.")
        }
    }

    // MARK: older format

    private mutating func readOlder(_ root: XMLElement) throws {
        let scale = 72.0 / 1440
        for shape in root.first("DrawCommands")?.elements ?? [] {
            size.width = max(size.width, (shape.number("X") + shape.number("Width")) * scale)
            size.height = max(size.height, (shape.number("Y") + shape.number("Height")) * scale)
        }
        // The size is given as it comes off the roll, positions as you read it.
        if root.value("PaperOrientation") != "Portrait" { size = CGSize(width: size.height, height: size.width) }
        for info in root.elements where info.name == "ObjectInfo" {
            guard let bounds = info.first("Bounds"), let e = info.elements.first(where: { $0.name != "Bounds" }) else { continue }
            let box = CGRect(x: bounds.number("X") * scale, y: bounds.number("Y") * scale,
                             width: bounds.number("Width") * scale, height: bounds.number("Height") * scale)
            objects.append(try object(e, box: box) { e in
                let runs = (e.first("StyledText")?.elements ?? []).map { element -> Run in
                    let font = element.first("Attributes")?.first("Font")
                    return Run(text: element.value("String"), font: font?.attribute("Family") ?? "Helvetica",
                               size: Double(font?.attribute("Size") ?? "") ?? 12, bold: font?.attribute("Bold") == "True",
                               italic: font?.attribute("Italic") == "True", underline: font?.attribute("Underline") == "True",
                               gray: element.first("Attributes")?.first("ForeColor")?.gray ?? 0)
                }
                return runs
            })
        }
    }

    // MARK: newer format

    private mutating func readNewer(_ root: XMLElement) throws {
        // DYMORect is the part inside the margins; the smaller margin is the
        // one on the three sides that don't lead into the printer.
        guard let rect = root.first("DYMORect") else { throw LabelError(message: "The label has no usable size.") }
        let area = Label.box(rect), margin = min(area.minX, area.minY)
        size = CGSize(width: area.maxX + margin, height: area.maxY + margin)
        for e in root.first("DynamicLayoutManager")?.first("LabelObjects")?.elements ?? [] {
            guard let layout = e.first("ObjectLayout") else { throw LabelError(message: "\(e.value("Name")) has no position.") }
            objects.append(try object(e, box: Label.box(layout)) { e in
                let lines = (e.first("FormattedText")?.elements ?? []).filter { $0.name == "LineTextSpan" }
                return lines.enumerated().flatMap { i, line -> [Run] in
                    var runs = line.elements.filter { $0.name == "TextSpan" }.map { span -> Run in
                        let font = span.first("FontInfo")
                        return Run(text: span.value("Text"), font: font?.value("FontName") ?? "Helvetica",
                                   size: Double(font?.value("FontSize") ?? "") ?? 12, bold: font?.value("IsBold") == "True",
                                   italic: font?.value("IsItalic") == "True", underline: font?.value("IsUnderline") == "True",
                                   gray: font?.first("FontBrush")?.first("SolidColorBrush")?.first("Color")?.gray ?? 0)
                    }
                    if i > 0 { runs.insert(Run(text: "\n", size: runs.first?.size ?? 12), at: 0) }
                    return runs
                }
            })
        }
    }

    private static func box(_ e: XMLElement) -> CGRect {
        let at = e.first("DYMOPoint"), size = e.first("Size")
        func points(_ s: String?) -> Double { (Double(s ?? "") ?? 0) * 72 }
        return CGRect(x: points(at?.value("X")), y: points(at?.value("Y")),
                      width: points(size?.value("Width")), height: points(size?.value("Height")))
    }

    // MARK: both

    private func object(_ e: XMLElement, box: CGRect, runs: (XMLElement) -> [Run]) throws -> LabelObject {
        let name = e.value("Name")
        func either(_ a: String, _ b: String) -> String { e.value(a).isEmpty ? e.value(b) : e.value(a) }
        if e.value("IsMirrored") == "True" { throw LabelError(message: "\(name): mirrored objects are not supported.") }
        if !e.value("LinkedObjectName").isEmpty { throw LabelError(message: "\(name): linked objects are not supported.") }
        let h = e.value("HorizontalAlignment")
        let content: Content
        switch e.name ?? "" {
        case "TextObject", "AddressObject":
            let fit: Fit
            switch either("TextFitMode", "FitMode") {
            case "AlwaysFit": fit = .fill
            case "ShrinkToFit": fit = .shrink
            default: fit = e.name == "AddressObject" ? .shrink : .wrap
            }
            content = .text(runs(e), h: h, v: e.value("VerticalAlignment"), fit: fit,
                            stacked: either("Verticalized", "IsVertical") == "True")
        case "BarcodeObject", "QRCodeObject":
            let data = e.first("Data")
            let strings = data?.first("MultiDataString")?.elements.map { $0.stringValue ?? "" }
            let font = e.first("TextFont")?.attribute("Size") ?? e.first("FontInfo")?.value("FontSize")
            content = .barcode(type: e.name == "QRCodeObject" ? "QRCode" : either("Type", "BarcodeFormat"),
                               text: strings?.joined() ?? data?.stringValue ?? e.value("Text"),
                               size: e.value("Size"), caption: e.name == "QRCodeObject" ? "None" : e.value("TextPosition"),
                               captionSize: Double(font ?? "") ?? 8, h: h)
        case "ImageObject":
            content = .image(base64: either("Image", "Data"), stretch: e.value("ScaleMode") == "Fill")
        case "ShapeObject":
            let width = Double(e.value("LineWidth")).map { $0 / 20 } ?? Double(e.value("OutlineThickness")) ?? 1
            let fill = e.first("FillColor") ?? e.first("Brushes")?.first("FillBrush")?.first("SolidColorBrush")?.first("Color")
            content = .shape(kind: either("ShapeType", "Shape"), lineWidth: width, fill: fill?.gray)
        default:
            throw LabelError(message: "\(name): \(e.name ?? "?") is not supported.")
        }
        return LabelObject(name: name, content: content, box: box,
                           degrees: Double(e.value("Rotation").replacingOccurrences(of: "Rotation", with: "")) ?? 0)
    }

    /// The label with a website's own values put into its named objects.
    func filled(with record: [String: String]) throws -> Label {
        var label = self
        for (name, value) in record {
            guard let i = objects.firstIndex(where: { $0.name == name }) else {
                throw LabelError(message: "The label has nothing named \(name).")
            }
            switch objects[i].content {
            case .text(let runs, let h, let v, let fit, let stacked):
                var run = runs.first { $0.text != "\n" } ?? Run(text: "")
                run.text = value
                label.objects[i].content = .text([run], h: h, v: v, fit: fit, stacked: stacked)
            case .barcode(let type, _, let size, let caption, let captionSize, let h):
                label.objects[i].content = .barcode(type: type, text: value, size: size, caption: caption, captionSize: captionSize, h: h)
            case .image(_, let stretch):
                label.objects[i].content = .image(base64: value, stretch: stretch)
            case .shape:
                throw LabelError(message: "\(name) is a shape, so it can't be given a value.")
            }
        }
        return label
    }

    /// One dictionary for each label in a label set: object name to value.
    static func records(xml: String) throws -> [[String: String]] {
        if xml.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return [] }
        guard let root = try? XMLDocument(xmlString: xml, options: .nodeLoadExternalEntitiesNever).rootElement() else {
            throw LabelError(message: "The label data could not be read.")
        }
        return root.elements.filter { $0.name == "LabelRecord" }.map { record in
            var values: [String: String] = [:]
            for data in record.elements where data.name == "ObjectData" {
                // Marked-up text: keep its line breaks, drop the styling.
                for br in (try? data.nodes(forXPath: ".//br")) ?? [] { br.stringValue = "\n" }
                values[data.attribute("Name") ?? ""] = data.stringValue ?? ""
            }
            return values
        }
    }
}

extension XMLElement {
    var elements: [XMLElement] { (children ?? []).compactMap { $0 as? XMLElement } }
    func first(_ name: String) -> XMLElement? { elements.first { $0.name == name } }
    func value(_ name: String) -> String { first(name)?.stringValue ?? "" }
    func attribute(_ name: String) -> String? { attribute(forName: name)?.stringValue }
    func number(_ name: String) -> Double { Double(attribute(name) ?? "") ?? 0 }

    /// How light a color is, from 0 (black) to 1. nil when it is see-through.
    var gray: Double? {
        let old = attribute("Alpha") != nil
        func part(_ long: String, _ short: String) -> Double { old ? number(long) / 255 : number(short) }
        guard part("Alpha", "A") > 0 else { return nil }
        return 0.3 * part("Red", "R") + 0.59 * part("Green", "G") + 0.11 * part("Blue", "B")
    }
}
