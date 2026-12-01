// Genera l'icns de Favàritx a partir del logotip SVG (silueta del far).
// Ús: make-icon <logo.png> <sortida.icns>
import AppKit
import Foundation

func die(_ m: String) -> Never {
    FileHandle.standardError.write(Data((m + "\n").utf8))
    exit(1)
}

let args = CommandLine.arguments
guard args.count >= 3 else { die("ús: make-icon <logo.png> <sortida.icns>") }
let srcPath = args[1]
let outPath = args[2]

guard let logoImage = NSImage(contentsOfFile: srcPath) else { die("no puc llegir \(srcPath)") }
guard let cgLogo = logoImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    die("no puc obtenir CGImage")
}

let sizes = [16, 32, 64, 128, 256, 512, 1024]

func render(_ px: Int) -> CGImage? {
    let s = CGFloat(px)
    guard let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8,
                              bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    ctx.interpolationQuality = .high

    // fons: cercle arrodonit fosc amb una mica de blau nocturn
    let inset = s * 0.06
    let rect = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let radius = rect.width * 0.225
    let bg = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    ctx.addPath(bg)
    ctx.clip()
    if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                             colors: [CGColor(red: 0.06, green: 0.09, blue: 0.16, alpha: 1),
                                      CGColor(red: 0.02, green: 0.03, blue: 0.06, alpha: 1)] as CFArray,
                             locations: [0, 1]) {
        ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: s), end: CGPoint(x: 0, y: 0), options: [])
    }

    // el far, en blanc, centrat i amb marge
    let artH = rect.height * 0.82
    let artW = artH * (CGFloat(cgLogo.width) / CGFloat(cgLogo.height))
    let artRect = CGRect(x: (s - artW) / 2, y: (s - artH) / 2 - s * 0.01, width: artW, height: artH)

    // tintem la silueta: omplim de blanc i hi enganxem només l'alfa del logotip
    if let tint = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
        tint.interpolationQuality = .high
        tint.clear(CGRect(x: 0, y: 0, width: s, height: s))
        tint.setFillColor(CGColor(red: 0.93, green: 0.95, blue: 1.0, alpha: 1))
        tint.fill(artRect)
        tint.setBlendMode(.destinationIn)
        tint.draw(cgLogo, in: artRect)
        if let tintImg = tint.makeImage() {
            ctx.setBlendMode(.normal)
            ctx.draw(tintImg, in: CGRect(x: 0, y: 0, width: s, height: s))
        }
    }
    return ctx.makeImage()
}

let tmp = NSTemporaryDirectory() + "favaritx-icon"
try? FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
let iconset = tmp + "/Favaritx.iconset"
try? FileManager.default.removeItem(atPath: iconset)
try! FileManager.default.createDirectory(atPath: iconset, withIntermediateDirectories: true)

for px in sizes {
    guard let img = render(px) else { die("render fallit a \(px)") }
    let rep = NSBitmapImageRep(cgImage: img)
    guard let data = rep.representation(using: .png, properties: [:]) else { die("png fallit") }
    let names = px == 16 ? ["icon_16x16.png"] :
                px == 32 ? ["icon_16x16@2x.png", "icon_32x32.png"] :
                px == 64 ? ["icon_32x32@2x.png"] :
                px == 128 ? ["icon_128x128.png"] :
                px == 256 ? ["icon_128x128@2x.png", "icon_256x256.png"] :
                px == 512 ? ["icon_256x256@2x.png", "icon_512x512.png"] :
                            ["icon_512x512@2x.png"]
    for n in names { try! data.write(to: URL(fileURLWithPath: iconset + "/" + n)) }
}

let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset, "-o", outPath]
try! p.run()
p.waitUntilExit()
if p.terminationStatus != 0 { die("iconutil ha fallat") }
print("icns generat: \(outPath)")
