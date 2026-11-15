// Draws the app icon: deep-water gradient, light rays, bubbles, one golden swimmer.
// Usage: swift tools/make_icon.swift out.png
import AppKit
let S: CGFloat = 1024
let cs = CGColorSpaceCreateDeviceRGB()
let ctx = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
func col(_ r: CGFloat,_ g: CGFloat,_ b: CGFloat,_ a: CGFloat = 1) -> CGColor { CGColor(red: r, green: g, blue: b, alpha: a) }
// y up in CG: top = 1024
let bg = CGGradient(colorsSpace: cs, colors: [col(0.45,0.88,0.90), col(0.10,0.55,0.70), col(0.03,0.20,0.40)] as CFArray, locations: [0,0.45,1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: 512, y: 1024), end: CGPoint(x: 512, y: 0), options: [])
// light rays
ctx.saveGState()
for (i, x) in [200.0, 420, 640, 860].enumerated() {
    let w = 70.0 + Double(i % 2) * 40
    ctx.beginPath()
    ctx.move(to: CGPoint(x: x - w/2 + 100, y: 1024)); ctx.addLine(to: CGPoint(x: x + w/2 + 100, y: 1024))
    ctx.addLine(to: CGPoint(x: x - 260 + w, y: 0)); ctx.addLine(to: CGPoint(x: x - 260 - w, y: 0)); ctx.closePath()
    ctx.setFillColor(col(1,1,1,0.07)); ctx.fillPath()
}
ctx.restoreGState()
// bubbles
for (x,y,r) in [(170.0,300.0,26.0),(230,430,14),(120,520,10),(820,720,22),(880,820,12),(760,880,9),(300,820,15)] {
    let rect = CGRect(x: x-r, y: y-r, width: 2*r, height: 2*r)
    ctx.setFillColor(col(1,1,1,0.12)); ctx.fillEllipse(in: rect)
    ctx.setStrokeColor(col(1,1,1,0.55)); ctx.setLineWidth(3); ctx.strokeEllipse(in: rect)
    ctx.setFillColor(col(1,1,1,0.7)); ctx.fillEllipse(in: CGRect(x: x-r*0.5, y: y+r*0.1, width: r*0.45, height: r*0.45))
}
// fish: spine curve from head (right, upper) to tail (left, lower)
let head = CGPoint(x: 760, y: 640)
func spine(_ t: CGFloat) -> CGPoint { // t 0 head ... 1 tail
    let x = head.x - t * 520
    let y = head.y - t * 120 + sin(t * 2 * .pi * 0.95) * 120 * t
    return CGPoint(x: x, y: y)
}
func width(_ t: CGFloat) -> CGFloat { // half thickness
    if t < 0.12 { return 70 * sqrt(t / 0.12) * 0.9 + 12 }
    return 82 * pow(1 - (t - 0.12) / 0.88, 0.8) + 10
}
var top: [CGPoint] = [], bot: [CGPoint] = []
let n = 60
for i in 0...n {
    let t = CGFloat(i) / CGFloat(n)
    let p = spine(t), q = spine(min(1, t + 0.01)), p0 = spine(max(0, t - 0.01))
    let dx = q.x - p0.x, dy = q.y - p0.y, l = max(0.001, hypot(dx, dy))
    let nx = -dy / l, ny = dx / l, w = width(t)
    top.append(CGPoint(x: p.x + nx * w, y: p.y + ny * w)); bot.append(CGPoint(x: p.x - nx * w, y: p.y - ny * w))
}
// tail fin
let tb = spine(0.9)
let tdir = CGPoint(x: -1, y: 0.05)
let tdl = hypot(tdir.x, tdir.y)
let tfwd = CGPoint(x: tdir.x / tdl, y: tdir.y / tdl), tside = CGPoint(x: -tfwd.y, y: tfwd.x)
func tp(_ f: CGFloat,_ s: CGFloat) -> CGPoint { CGPoint(x: tb.x + tfwd.x*f + tside.x*s, y: tb.y + tfwd.y*f + tside.y*s) }
let tail = CGMutablePath()
tail.move(to: tp(0, 20))
tail.addQuadCurve(to: tp(190, 130), control: tp(90, 110))
tail.addQuadCurve(to: tp(130, 0), control: tp(120, 50))
tail.addQuadCurve(to: tp(190, -130), control: tp(120, -50))
tail.addQuadCurve(to: tp(0, -20), control: tp(90, -110))
tail.closeSubpath()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 30, color: col(0,0.1,0.25,0.5))
ctx.addPath(tail); ctx.setFillColor(col(1.0,0.55,0.25,0.9)); ctx.fillPath()
let body = CGMutablePath()
body.move(to: top[0]); for p in top { body.addLine(to: p) }; for p in bot.reversed() { body.addLine(to: p) }; body.closeSubpath()
ctx.saveGState(); ctx.addPath(body); ctx.clip()
ctx.setShadow(offset: .zero, blur: 0, color: nil)
let fg = CGGradient(colorsSpace: cs, colors: [col(1.0,0.93,0.45), col(1.0,0.72,0.25), col(0.95,0.45,0.2)] as CFArray, locations: [0,0.55,1])!
ctx.drawLinearGradient(fg, start: CGPoint(x: 500, y: 800), end: CGPoint(x: 500, y: 450), options: [.drawsAfterEndLocation,.drawsBeforeStartLocation])
// stripes
ctx.setStrokeColor(col(0.9,0.35,0.15,0.35)); ctx.setLineWidth(18)
for t in stride(from: 0.28, through: 0.8, by: 0.13) {
    let p = spine(CGFloat(t)); ctx.move(to: CGPoint(x: p.x - 8, y: p.y - 130)); ctx.addLine(to: CGPoint(x: p.x + 8, y: p.y + 130)); ctx.strokePath()
}
ctx.restoreGState()
// eye
let e = CGPoint(x: spine(0.08).x + 4, y: spine(0.08).y + 22)
ctx.setFillColor(col(1,1,1)); ctx.fillEllipse(in: CGRect(x: e.x-30, y: e.y-30, width: 60, height: 60))
ctx.setFillColor(col(0.05,0.1,0.2)); ctx.fillEllipse(in: CGRect(x: e.x-18, y: e.y-20, width: 38, height: 38))
ctx.setFillColor(col(1,1,1)); ctx.fillEllipse(in: CGRect(x: e.x-4, y: e.y+2, width: 12, height: 12))
let img = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: img)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
