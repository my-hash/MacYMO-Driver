// Reads a printed page the way a person or scanner would, for test_server.py.
//   look page FILE.pdf NUMBER    size, ink edges, barcodes and text, as JSON
//   look trust FILE.crt HOST     would macOS accept this certificate, once trusted?
import AppKit
import Vision

let args = CommandLine.arguments
if args[1] == "trust" {
    let pem = try String(contentsOfFile: args[2], encoding: .utf8).split(separator: "\n").filter { !$0.hasPrefix("-") }.joined()
    let certificate = SecCertificateCreateWithData(nil, Data(base64Encoded: pem)! as CFData)!
    var trust: SecTrust?
    SecTrustCreateWithCertificates(certificate, SecPolicyCreateSSL(true, args[3] as CFString), &trust)
    SecTrustSetAnchorCertificates(trust!, [certificate] as CFArray)
    var error: CFError?
    print(SecTrustEvaluateWithError(trust!, &error) ? "yes" : "no: \(error!)")
    exit(0)
}
let document = CGPDFDocument(URL(fileURLWithPath: args[2]) as CFURL)!
let page = document.page(at: Int(args[3])!)!, box = page.getBoxRect(.mediaBox), scale = 300.0 / 72, edge = 60
let w = Int(box.width * scale), h = Int(box.height * scale)
let ctx = CGContext(data: nil, width: w + 2 * edge, height: h + 2 * edge, bitsPerComponent: 8, bytesPerRow: w + 2 * edge,
                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
ctx.setFillColor(gray: 1, alpha: 1)
ctx.fill(CGRect(x: 0, y: 0, width: w + 2 * edge, height: h + 2 * edge))
ctx.translateBy(x: Double(edge), y: Double(edge))
ctx.scaleBy(x: scale, y: scale)
ctx.drawPDFPage(page)
let pixels = ctx.data!.assumingMemoryBound(to: UInt8.self)
var ink = [w, h, 0, 0]
for y in 0..<h { for x in 0..<w where pixels[(y + edge) * ctx.bytesPerRow + x + edge] < 128 {
    ink = [min(ink[0], x), min(ink[1], y), max(ink[2], x + 1), max(ink[3], y + 1)]
} }
let codes = VNDetectBarcodesRequest(), words = VNRecognizeTextRequest()
words.usesLanguageCorrection = false
try VNImageRequestHandler(cgImage: ctx.makeImage()!).perform([codes, words])
let result: [String: Any] = [
    "pages": document.numberOfPages, "size": [box.width, box.height], "ink": ink.map { Double($0) / scale },
    "codes": (codes.results ?? []).map { [$0.symbology.rawValue, $0.payloadStringValue ?? ""] },
    "text": (words.results ?? []).sorted { $0.boundingBox.midY > $1.boundingBox.midY }.compactMap { $0.topCandidates(1).first?.string }]
print(String(decoding: try JSONSerialization.data(withJSONObject: result), as: UTF8.self))
