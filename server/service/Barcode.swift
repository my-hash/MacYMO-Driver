import CoreImage
import Foundation

/// The dark and light modules of a barcode, row by row. A 1D barcode is one row.
enum Barcode {
    static func modules(type: String, text: String) throws -> [[Bool]] {
        let kind = type.lowercased().filter { $0.isLetter || $0.isNumber }
        func bad(_ why: String) -> LabelError { LabelError(message: "\(type) barcode: \(why)") }
        guard !text.isEmpty else { throw bad("there is no text to encode.") }
        let digits = text.compactMap { $0.isASCII ? $0.wholeNumberValue : nil }
        let onlyDigits = digits.count == text.count

        switch kind {
        case "qrcode": return try generate("CIQRCodeGenerator", Data(text.utf8), ["inputCorrectionLevel": "M"], bad)
        case "pdf417": return try generate("CIPDF417BarcodeGenerator", Data(text.utf8), [:], bad)
        case "code128", "code128auto", "code128a", "code128b", "code128c":
            guard let data = text.data(using: .ascii) else { throw bad("only plain letters, digits and signs fit.") }
            let rows = try generate("CICode128BarcodeGenerator", data, ["inputQuietSpace": 0, "inputBarcodeHeight": 1], bad)
            return [rows[0]]
        case "code39":
            var bits: [Bool] = []
            for c in "*" + text.uppercased() + "*" {
                guard let p = code39[c], !text.contains("*") else { throw bad("“\(c)” can't be encoded.") }
                bits += bars(p) + [false]
            }
            return [bits.dropLast()]
        case "codabar":
            let body = text.uppercased()
            let framed = "ABCD".contains(body.first!) && "ABCD".contains(body.last!) && body.count > 2 ? body : "A" + body + "A"
            var bits: [Bool] = []
            for (i, c) in framed.enumerated() {
                let end = i == 0 || i == framed.count - 1
                guard let p = codabar[c], end || !"ABCD".contains(c) else { throw bad("“\(c)” can't be encoded.") }
                bits += bars(p) + [false]
            }
            return [bits.dropLast()]
        case "itf14", "interleaved2of5", "itf":
            var d = digits
            if kind == "itf14", d.count == 13 { d.append(check(d)) }
            if kind == "itf14", d.count != 14 || d.last != check(d.dropLast()) { throw bad("it needs 14 digits, the last one a check digit.") }
            guard onlyDigits, d.count % 2 == 0 else { throw bad("it needs an even number of digits.") }
            var bits = bars("nnnn")
            for i in stride(from: 0, to: d.count, by: 2) {
                bits += bars(String(zip(itf[d[i]], itf[d[i + 1]]).flatMap { [$0, $1] }))
            }
            return [bits + bars("wnn")]
        case "ean13", "upca", "ean8":
            let length = kind == "ean13" ? 13 : kind == "upca" ? 12 : 8
            var d = digits
            if d.count == length - 1 { d.append(check(d)) }
            guard onlyDigits, d.count == length else { throw bad("it needs \(length - 1) or \(length) digits.") }
            guard d.last == check(d.dropLast()) else { throw bad("the last digit should be \(check(d.dropLast())).") }
            // UPC-A is EAN-13 with a zero in front.
            if kind == "upca" { d.insert(0, at: 0) }
            let parity = kind == "ean8" ? "LLLL" : ean13Parity[d.removeFirst()]
            var bits = "101"
            for (digit, side) in zip(d, parity) { bits += side == "L" ? left[digit] : String(flip(left[digit]).reversed()) }
            bits += "01010"
            for digit in d.dropFirst(parity.count) { bits += flip(left[digit]) }
            return [(bits + "101").map { $0 == "1" }]
        default: throw bad("this type is not supported.")
        }
    }

    private static func generate(_ filter: String, _ message: Data, _ options: [String: Any],
                                 _ bad: (String) -> LabelError) throws -> [[Bool]] {
        guard let image = CIFilter(name: filter, parameters: options.merging(["inputMessage": message]) { a, _ in a })?.outputImage,
              image.extent.width > 0, image.extent.width < 5000 else { throw bad("this text can't be encoded.") }
        let w = Int(image.extent.width), h = Int(image.extent.height)
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        CIContext(options: [.useSoftwareRenderer: true]).render(image, toBitmap: &pixels, rowBytes: w * 4,
                                                                bounds: image.extent, format: .RGBA8, colorSpace: nil)
        return (0..<h).map { y in (0..<w).map { x in pixels[(y * w + x) * 4] < 128 } }
    }

    /// GS1 check digit: every other digit counts three times, from the right.
    private static func check<S: BidirectionalCollection>(_ d: S) -> Int where S.Element == Int {
        (10 - d.reversed().enumerated().reduce(0) { $0 + $1.element * ($1.offset % 2 == 0 ? 3 : 1) } % 10) % 10
    }

    /// "nwn" to modules: bars and spaces take turns, wide is three times narrow.
    private static func bars(_ pattern: String) -> [Bool] {
        pattern.enumerated().flatMap { i, c in Array(repeating: i % 2 == 0, count: c == "w" ? 3 : 1) }
    }
    private static func flip(_ s: String) -> String { String(s.map { $0 == "1" ? "0" : "1" }) }

    private static let left = ["0001101", "0011001", "0010011", "0111101", "0100011", "0110001", "0101111", "0111011", "0110111", "0001011"]
    private static let ean13Parity = ["LLLLLL", "LLGLGG", "LLGGLG", "LLGGGL", "LGLLGG", "LGGLLG", "LGGGLL", "LGLGLG", "LGLGGL", "LGGLGL"]
    private static let itf = ["nnwwn", "wnnnw", "nwnnw", "wwnnn", "nnwnw", "wnwnn", "nwwnn", "nnnww", "wnnwn", "nwnwn"]
    private static let code39: [Character: String] = [
        "0": "nnnwwnwnn", "1": "wnnwnnnnw", "2": "nnwwnnnnw", "3": "wnwwnnnnn", "4": "nnnwwnnnw", "5": "wnnwwnnnn",
        "6": "nnwwwnnnn", "7": "nnnwnnwnw", "8": "wnnwnnwnn", "9": "nnwwnnwnn", "A": "wnnnnwnnw", "B": "nnwnnwnnw",
        "C": "wnwnnwnnn", "D": "nnnnwwnnw", "E": "wnnnwwnnn", "F": "nnwnwwnnn", "G": "nnnnnwwnw", "H": "wnnnnwwnn",
        "I": "nnwnnwwnn", "J": "nnnnwwwnn", "K": "wnnnnnnww", "L": "nnwnnnnww", "M": "wnwnnnnwn", "N": "nnnnwnnww",
        "O": "wnnnwnnwn", "P": "nnwnwnnwn", "Q": "nnnnnnwww", "R": "wnnnnnwwn", "S": "nnwnnnwwn", "T": "nnnnwnwwn",
        "U": "wwnnnnnnw", "V": "nwwnnnnnw", "W": "wwwnnnnnn", "X": "nwnnwnnnw", "Y": "wwnnwnnnn", "Z": "nwwnwnnnn",
        "-": "nwnnnnwnw", ".": "wwnnnnwnn", " ": "nwwnnnwnn", "$": "nwnwnwnnn", "/": "nwnwnnnwn", "+": "nwnnnwnwn",
        "%": "nnnwnwnwn", "*": "nwnnwnwnn"]
    private static let codabar: [Character: String] = [
        "0": "nnnnnww", "1": "nnnnwwn", "2": "nnnwnnw", "3": "wwnnnnn", "4": "nnwnnwn", "5": "wnnnnwn", "6": "nwnnnnw",
        "7": "nwnnwnn", "8": "nwwnnnn", "9": "wnnwnnn", "-": "nnnwwnn", "$": "nnwwnnn", ":": "wnnnwnw", "/": "wnwnnnw",
        ".": "wnwnwnn", "+": "nnwnwnw", "A": "nnwwnwn", "B": "nwnwnnw", "C": "nnnwnww", "D": "nnnwwwn"]
}
