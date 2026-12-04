// Tapa els noms de domini d'una captura del panell de Favàritx.
//
//   ./scripts/redactar.swift docs/img/panell.png docs/img/panell.png solid
//
// Els troba amb OCR (Vision) i els hi posa un mosaic o un rectangle opac al
// damunt. Serveix per publicar captures sense ensenyar quina activitat tens.
import Foundation
import Vision
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers

// Tapa els noms de domini d'una captura del panell: els troba amb OCR (Vision),
// que dona la caixa de cada línia, i els hi posa al damunt o bé un mosaic o bé
// un rectangle opac. La resta de la imatge queda intacta.
guard CommandLine.arguments.count == 4 else {
    print("us: scripts/redactar.swift <entrada.png> <sortida.png> [mosaic|solid]"); exit(2)
}
let inPath = CommandLine.arguments[1]
let outPath = CommandLine.arguments[2]
let mode = CommandLine.arguments[3]

guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: inPath) as CFURL, nil),
      let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
    print("no puc obrir la imatge"); exit(1)
}
let W = cg.width, H = cg.height

let req = VNRecognizeTextRequest()
req.recognitionLevel = .fast          // accurate falla en aquest entorn
req.usesLanguageCorrection = false
do { try VNImageRequestHandler(cgImage: cg, orientation: .up, options: [:]).perform([req]) }
catch { print("OCR falla: \(error)"); exit(1) }

/// L'OCR fica espais on no n'hi ha ("models.opencode. ai"): els traiem abans de
/// mirar. També acceptem que vingui enganxat el tipus de registre al darrere.
func looksLikeDomain(_ s: String) -> Bool {
    let t = s.replacingOccurrences(of: " ", with: "")
    guard t.count >= 6, !t.contains("/"), t.contains(".") else { return false }
    let parts = t.split(separator: ".")
    guard parts.count >= 2, let last = parts.last, last.count >= 2 else { return false }
    return last.allSatisfy { $0.isLetter }
}

var rects: [CGRect] = []
for obs in req.results ?? [] {
    guard let text = obs.topCandidates(1).first?.string, looksLikeDomain(text) else { continue }
    let b = obs.boundingBox
    let r = CGRect(x: b.minX * CGFloat(W), y: (1 - b.maxY) * CGFloat(H),
                   width: b.width * CGFloat(W), height: b.height * CGFloat(H))
    rects.append(r.insetBy(dx: -4, dy: -2))
}
print("dominis trobats: \(rects.count)")
guard !rects.isEmpty else { exit(1) }

let space = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0,
                          space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { exit(1) }
ctx.interpolationQuality = .none
ctx.draw(cg, in: CGRect(x: 0, y: 0, width: W, height: H))

for r in rects {
    let rect = CGRect(x: r.minX, y: CGFloat(H) - r.maxY, width: r.width, height: r.height)
    if mode == "mosaic", let patch = cg.cropping(to: rect) {
        // baixem la resolució i la tornem a pujar sense interpolar: mosaic
        let block = 6
        let sw2 = max(1, Int(rect.width) / block), sh2 = max(1, Int(rect.height) / block)
        if let small = CGContext(data: nil, width: sw2, height: sh2, bitsPerComponent: 8, bytesPerRow: 0,
                                 space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            small.interpolationQuality = .none
            small.draw(patch, in: CGRect(x: 0, y: 0, width: sw2, height: sh2))
            if let img = small.makeImage() {
                ctx.saveGState()
                ctx.interpolationQuality = .none
                ctx.draw(img, in: rect)
                ctx.restoreGState()
            }
        }
    } else {
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 3, cornerHeight: 3, transform: nil))
        ctx.setFillColor(CGColor(gray: 0.62, alpha: 1))
        ctx.fillPath()
        ctx.restoreGState()
    }
}

guard let out = ctx.makeImage(),
      let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: outPath) as CFURL,
                                                 UTType.png.identifier as CFString, 1, nil) else { exit(1) }
CGImageDestinationAddImage(dest, out, nil)
CGImageDestinationFinalize(dest)
print("escrit: \(outPath)")