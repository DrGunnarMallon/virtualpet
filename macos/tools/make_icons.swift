// Regenerates the macOS app icon set from branding/logo-1024.png.
// macOS icons keep a transparent margin around the artwork (824 of 1024 px), so the logo is scaled into it.
//
//   swift macos/tools/make_icons.swift            (run from the repository root)
import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let src = root.appendingPathComponent("branding/logo-1024.png")
let out = root.appendingPathComponent("macos/DesktopCats/Assets.xcassets/AppIcon.appiconset")

guard let source = CGImageSourceCreateWithURL(src as CFURL, nil),
      let logo = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
    fatalError("can't read \(src.path) (run this from the repository root)")
}
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func write(_ px: Int, _ name: String) {
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    let art = Double(px) * 824.0 / 1024.0
    let off = (Double(px) - art) / 2
    // a soft shadow under the tile, like other macOS icons
    ctx.setShadow(offset: CGSize(width: 0, height: -Double(px) * 0.01), blur: Double(px) * 0.02,
                  color: CGColor(gray: 0, alpha: 0.3))
    ctx.draw(logo, in: CGRect(x: off, y: off, width: art, height: art))
    let img = ctx.makeImage()!
    let dest = CGImageDestinationCreateWithURL(out.appendingPathComponent(name) as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, img, nil)
    CGImageDestinationFinalize(dest)
}

var images: [String] = []
for pt in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(pt)x\(pt)\(scale == 2 ? "@2x" : "").png"
        write(pt * scale, name)
        images.append("""
            { "filename" : "\(name)", "idiom" : "mac", "scale" : "\(scale)x", "size" : "\(pt)x\(pt)" }
        """)
    }
}
let json = """
{
  "images" : [
\(images.joined(separator: ",\n"))
  ],
  "info" : { "author" : "xcode", "version" : 1 }
}

"""
try json.write(to: out.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
print("Wrote \(images.count) icons to \(out.path)")
