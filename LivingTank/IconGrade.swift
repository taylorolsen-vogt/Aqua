import CoreGraphics
import CoreImage
import Foundation

/// The icon's finishing: it only touches the photograph of the tank, never the live tank. Deeper water
/// toward the bottom and edges, light from above, a gentle vignette, and a glow around the fish.
enum IconGrade {
    struct Look {
        let name: String
        let deep: (CGFloat, CGFloat, CGFloat)     // colour the water sinks into
        let light: (CGFloat, CGFloat, CGFloat)    // colour of the light from above
        let depth: CGFloat                         // how dark the bottom gets (0...1)
        let vignette: CGFloat
        let glow: CGFloat                          // bloom strength
        let shafts: CGFloat                        // strength of the light shafts
    }
    static let looks: [Look] = [
        Look(name: "A-deep", deep: (0.0, 0.05, 0.16), light: (0.55, 0.85, 1.0), depth: 0.75, vignette: 0.55, glow: 0.9, shafts: 0.22),
        Look(name: "B-lagoon", deep: (0.0, 0.14, 0.18), light: (0.7, 1.0, 0.9), depth: 0.65, vignette: 0.45, glow: 0.7, shafts: 0.30),
        Look(name: "C-violet", deep: (0.07, 0.02, 0.20), light: (0.75, 0.7, 1.0), depth: 0.8, vignette: 0.6, glow: 1.1, shafts: 0.18),
        Look(name: "D-bright", deep: (0.0, 0.10, 0.24), light: (0.9, 0.97, 1.0), depth: 0.5, vignette: 0.35, glow: 0.5, shafts: 0.35),
    ]

    static func render(_ raw: CGImage, turn: Double, look: Look, size: Int) -> CGImage {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let n = CGFloat(size)
        // 1. Turn the shot about its middle and crop the central square.
        let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        ctx.interpolationQuality = .high
        ctx.translateBy(x: n / 2, y: n / 2)
        ctx.rotate(by: CGFloat(turn))
        let r = CGFloat(raw.width)
        ctx.draw(raw, in: CGRect(x: -r / 2, y: -r / 2, width: r, height: r))
        ctx.rotate(by: -CGFloat(turn)); ctx.translateBy(x: -n / 2, y: -n / 2)
        var img = ctx.makeImage()!

        // 2. Bloom: the bright parts (the fish, caustics) spill a soft glow.
        if look.glow > 0 {
            let ci = CIImage(cgImage: img)
            if let f = CIFilter(name: "CIBloom") {
                f.setValue(ci, forKey: kCIInputImageKey)
                f.setValue(28, forKey: kCIInputRadiusKey)
                f.setValue(look.glow, forKey: kCIInputIntensityKey)
                if let o = f.outputImage, let cg = CIContext().createCGImage(o, from: ci.extent) { img = cg }
            }
        }

        // 3. Grade on top.
        let out = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        let rect = CGRect(x: 0, y: 0, width: n, height: n)
        out.draw(img, in: rect)
        func rgba(_ c: (CGFloat, CGFloat, CGFloat), _ a: CGFloat) -> CGColor { CGColor(colorSpace: space, components: [c.0, c.1, c.2, a])! }
        // Depth: CG's y is up, so y = 0 is the bottom of the picture.
        let depth = CGGradient(colorsSpace: space, colors: [rgba(look.deep, look.depth), rgba(look.deep, look.depth * 0.25), rgba(look.deep, 0)] as CFArray,
                               locations: [0, 0.45, 0.85])!
        out.drawLinearGradient(depth, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: n), options: [])
        // Light shafts from above, screened over.
        out.saveGState()
        out.setBlendMode(.screen)
        out.clip(to: rect)
        let shaft = CGGradient(colorsSpace: space, colors: [rgba(look.light, look.shafts), rgba(look.light, 0)] as CFArray, locations: [0, 1])!
        for (x, w, lean) in [(0.18, 0.10, 0.25), (0.42, 0.16, 0.2), (0.66, 0.09, 0.3), (0.86, 0.12, 0.22)] as [(CGFloat, CGFloat, CGFloat)] {
            out.saveGState()
            let path = CGMutablePath()
            path.move(to: CGPoint(x: (x - w * 0.4) * n, y: n))
            path.addLine(to: CGPoint(x: (x + w * 0.4) * n, y: n))
            path.addLine(to: CGPoint(x: (x + w * 0.4 - lean) * n, y: n * 0.05))
            path.addLine(to: CGPoint(x: (x - w * 0.4 - lean) * n, y: n * 0.05))
            path.closeSubpath()
            out.addPath(path); out.clip()
            out.drawLinearGradient(shaft, start: CGPoint(x: 0, y: n), end: CGPoint(x: 0, y: n * 0.05), options: [])
            out.restoreGState()
        }
        // A soft pool of light at the top.
        let top = CGGradient(colorsSpace: space, colors: [rgba(look.light, 0.35), rgba(look.light, 0)] as CFArray, locations: [0, 1])!
        out.drawRadialGradient(top, startCenter: CGPoint(x: n * 0.6, y: n * 1.05), startRadius: 0, endCenter: CGPoint(x: n * 0.6, y: n * 1.05), endRadius: n * 0.7, options: [])
        out.restoreGState()
        // Vignette.
        let vig = CGGradient(colorsSpace: space, colors: [rgba(look.deep, 0), rgba(look.deep, look.vignette), rgba((0, 0, 0), look.vignette + 0.2)] as CFArray,
                             locations: [0.55, 0.85, 1])!
        out.drawRadialGradient(vig, startCenter: CGPoint(x: n / 2, y: n / 2), startRadius: 0, endCenter: CGPoint(x: n / 2, y: n / 2), endRadius: n * 0.78, options: .drawsAfterEndLocation)
        return out.makeImage()!
    }
}
