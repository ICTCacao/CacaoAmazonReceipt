// アプリアイコンを描く。使い方: swift make-icon.swift <out.png>
// カカオ色の土台に、重なった領収書（下がギザギザの紙）と ¥ の印
import Foundation
import AppKit

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"
let canvas: CGFloat = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(canvas), pixelsHigh: Int(canvas),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
let gctx = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.current = gctx
let ctx = gctx.cgContext

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
    NSColor(calibratedRed: r/255, green: g/255, blue: b/255, alpha: a)
}
let cacaoTop = rgb(139, 82, 58)
let cacaoBottom = rgb(92, 50, 34)
let cream = rgb(250, 242, 232)
let paperShade = rgb(226, 210, 194)
let ink = rgb(120, 78, 58)
let accent = rgb(240, 168, 76)

// 1. 角丸の土台
let inset: CGFloat = 100
let base = NSRect(x: inset, y: inset, width: canvas - inset*2, height: canvas - inset*2)
let squircle = NSBezierPath(roundedRect: base, xRadius: base.width * 0.225, yRadius: base.width * 0.225)
ctx.saveGState()
squircle.addClip()
NSGradient(starting: cacaoTop, ending: cacaoBottom)!.draw(in: base, angle: -90)
NSGradient(starting: NSColor(white: 1, alpha: 0.10), ending: NSColor(white: 1, alpha: 0))!
    .draw(in: NSRect(x: base.minX, y: base.midY, width: base.width, height: base.height/2), angle: -90)

// 2. 領収書の紙（下がギザギザ）
func receipt(_ r: NSRect) -> NSBezierPath {
    let p = NSBezierPath()
    let teeth = 9
    let tw = r.width / CGFloat(teeth)
    let th: CGFloat = 26
    p.move(to: NSPoint(x: r.minX, y: r.maxY))
    p.line(to: NSPoint(x: r.maxX, y: r.maxY))
    p.line(to: NSPoint(x: r.maxX, y: r.minY + th))
    for i in 0..<teeth {
        let x0 = r.maxX - CGFloat(i) * tw
        p.line(to: NSPoint(x: x0 - tw/2, y: r.minY))
        p.line(to: NSPoint(x: x0 - tw, y: r.minY + th))
    }
    p.close()
    return p
}
func drawPaper(_ r: NSRect, angle: CGFloat, fill: NSColor) {
    ctx.saveGState()
    ctx.translateBy(x: r.midX, y: r.midY)
    ctx.rotate(by: angle * .pi / 180)
    ctx.translateBy(x: -r.midX, y: -r.midY)
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 34, color: NSColor(white: 0, alpha: 0.35).cgColor)
    fill.setFill()
    receipt(r).fill()
    ctx.restoreGState()
}
let paper = NSRect(x: 300, y: 210, width: 424, height: 600)
drawPaper(paper.offsetBy(dx: 40, dy: 10), angle: -9, fill: paperShade)
drawPaper(paper.offsetBy(dx: 20, dy: 5), angle: -4, fill: rgb(238, 226, 212))
drawPaper(paper, angle: 2, fill: cream)

// 3. 一番上の紙の中身（¥ の丸と行）
ctx.saveGState()
ctx.translateBy(x: paper.midX, y: paper.midY)
ctx.rotate(by: 2 * .pi / 180)
ctx.translateBy(x: -paper.midX, y: -paper.midY)

let circleR: CGFloat = 92
let cc = NSPoint(x: paper.midX, y: paper.maxY - 150)
accent.setFill()
NSBezierPath(ovalIn: NSRect(x: cc.x - circleR, y: cc.y - circleR, width: circleR*2, height: circleR*2)).fill()
let yen = NSAttributedString(string: "¥", attributes: [
    .font: NSFont.systemFont(ofSize: 136, weight: .heavy),
    .foregroundColor: NSColor.white,
])
let ys = yen.size()
yen.draw(at: NSPoint(x: cc.x - ys.width/2, y: cc.y - ys.height/2 + 2))

ink.withAlphaComponent(0.55).setFill()
let rows: [(CGFloat, CGFloat)] = [(0.78, 0), (0.62, 0), (0.70, 0)]
var y = cc.y - circleR - 70
for (w, _) in rows {
    let left = NSRect(x: paper.minX + 60, y: y, width: (paper.width - 120) * w * 0.62, height: 22)
    NSBezierPath(roundedRect: left, xRadius: 11, yRadius: 11).fill()
    let right = NSRect(x: paper.maxX - 60 - 70, y: y, width: 70, height: 22)
    NSBezierPath(roundedRect: right, xRadius: 11, yRadius: 11).fill()
    y -= 58
}
// 合計の線
ink.withAlphaComponent(0.8).setFill()
NSBezierPath(rect: NSRect(x: paper.minX + 60, y: y + 26, width: paper.width - 120, height: 6)).fill()
NSBezierPath(roundedRect: NSRect(x: paper.maxX - 60 - 130, y: y - 22, width: 130, height: 30), xRadius: 15, yRadius: 15).fill()
ctx.restoreGState()

ctx.restoreGState()
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("作成: \(out)")
