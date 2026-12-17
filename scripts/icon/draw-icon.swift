// アプリのアイコンを描いて PNG にする。オーディオインターフェースの前面パネル（黒い筐体、レベルメーターの液晶、
// 白い指示線のノブ）を図形だけで描く。メーカーのロゴや名前は使わない。SF Symbols も使わない（アプリのアイコンには使えない）。
// 使い方: swift scripts/icon/draw-icon.swift <出力.png> [一辺のピクセル数（既定 1024）]
import AppKit

let arguments = CommandLine.arguments
guard arguments.count >= 2 else {
    fputs("使い方: draw-icon.swift <出力.png> [size]\n", stderr)
    exit(2)
}
let size = arguments.count >= 3 ? Int(arguments[2]) ?? 1024 : 1024
let scale = CGFloat(size) / 1024

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255, alpha: alpha
    )
}

func point(_ center: NSPoint, _ degrees: CGFloat, _ radius: CGFloat) -> NSPoint {
    let angle = degrees * .pi / 180
    return NSPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
}

let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let context = NSGraphicsContext.current!.cgContext
context.scaleBy(x: scale, y: scale)

// 筐体：黒いアルミ（macOS のアイコンの格子：1024 の中に 824、角の半径 185）
let body = NSRect(x: 100, y: 100, width: 824, height: 824)
let bodyPath = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)
context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0x000000, 0.5).cgColor)
color(0x101113).setFill()
bodyPath.fill()
context.restoreGState()
NSGradient(colors: [color(0x2C2E32), color(0x18191C), color(0x0E0F11)])!.draw(in: bodyPath, angle: -90)
// ヘアライン（横の細い筋）
context.saveGState()
bodyPath.addClip()
for y in stride(from: 104, to: 924, by: 6) {
    color(0xFFFFFF, y % 12 == 2 ? 0.025 : 0.012).setFill()
    NSRect(x: 100, y: CGFloat(y), width: 824, height: 2).fill()
}
context.restoreGState()
// 上の縁の光
let rim = NSBezierPath(roundedRect: body.insetBy(dx: 3, dy: 3), xRadius: 182, yRadius: 182)
rim.lineWidth = 4
color(0xFFFFFF, 0.08).setStroke()
rim.stroke()

// 液晶：濃い紺の画面に、8 本のレベルメーター（緑・黄・赤）
let screen = NSRect(x: 214, y: 640, width: 596, height: 196)
let screenPath = NSBezierPath(roundedRect: screen, xRadius: 26, yRadius: 26)
color(0x000000).setFill()
NSBezierPath(roundedRect: screen.insetBy(dx: -10, dy: -10), xRadius: 34, yRadius: 34).fill()
NSGradient(starting: color(0x0B1B33), ending: color(0x050B16))!.draw(in: screenPath, angle: -90)
let levels: [Int] = [9, 12, 7, 11, 13, 8, 10, 6]
let segments = 14
for (index, level) in levels.enumerated() {
    let x = screen.minX + 40 + CGFloat(index) * 66
    for segment in 0..<segments {
        let y = screen.minY + 24 + CGFloat(segment) * 11
        let lit = segment < level
        let hue: UInt32 = segment >= 12 ? 0xFF453A : segment >= 9 ? 0xFFD60A : 0x30D158
        color(hue, lit ? 1 : 0.13).setFill()
        NSBezierPath(roundedRect: NSRect(x: x, y: y, width: 50, height: 7), xRadius: 2, yRadius: 2).fill()
    }
}
// 液晶の映り込み
context.saveGState()
screenPath.addClip()
NSGradient(starting: color(0xFFFFFF, 0.10), ending: color(0xFFFFFF, 0))!.draw(
    in: NSRect(x: screen.minX, y: screen.midY, width: screen.width, height: screen.height / 2), angle: -90
)
context.restoreGState()

// ノブ：目盛りの点、影、ローレットの輪、上面、白い指示線
let center = NSPoint(x: 512, y: 384)
let start: CGFloat = 225, sweep: CGFloat = 270, ticks = 11, capTick = 7
for index in 0..<ticks {
    let angle = start - sweep * CGFloat(index) / CGFloat(ticks - 1)
    let dot = point(center, angle, 236)
    let radius: CGFloat = index == capTick ? 11 : 7
    (index == capTick ? color(0xFF453A) : color(0xFFFFFF, index < capTick ? 0.75 : 0.28)).setFill()
    NSBezierPath(ovalIn: NSRect(x: dot.x - radius, y: dot.y - radius, width: radius * 2, height: radius * 2)).fill()
}
let knobRadius: CGFloat = 196
let knobRect = NSRect(x: center.x - knobRadius, y: center.y - knobRadius, width: knobRadius * 2, height: knobRadius * 2)
context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: -16), blur: 30, color: color(0x000000, 0.8).cgColor)
color(0x1A1B1E).setFill()
NSBezierPath(ovalIn: knobRect).fill()
context.restoreGState()
NSGradient(starting: color(0x3C3F45), ending: color(0x0C0D0F))!.draw(in: NSBezierPath(ovalIn: knobRect), angle: -90)
// ローレット（細かい刻み）
context.saveGState()
NSBezierPath(ovalIn: knobRect).addClip()
for index in 0..<72 {
    let angle = CGFloat(index) * 5
    let path = NSBezierPath()
    path.move(to: point(center, angle, knobRadius - 22))
    path.line(to: point(center, angle, knobRadius + 2))
    path.lineWidth = 3
    color(0x000000, 0.35).setStroke()
    path.stroke()
}
context.restoreGState()
let topRadius = knobRadius - 30
let top = NSBezierPath(ovalIn: NSRect(x: center.x - topRadius, y: center.y - topRadius, width: topRadius * 2, height: topRadius * 2))
NSGradient(colors: [color(0x2E3035), color(0x1A1B1F), color(0x121316)])!.draw(in: top, relativeCenterPosition: NSPoint(x: -0.35, y: 0.5))
let topRim = NSBezierPath(ovalIn: NSRect(x: center.x - topRadius, y: center.y - topRadius, width: topRadius * 2, height: topRadius * 2))
topRim.lineWidth = 3
color(0xFFFFFF, 0.10).setStroke()
topRim.stroke()
let pointerAngle = start - sweep * CGFloat(capTick - 1) / CGFloat(ticks - 1)
let pointer = NSBezierPath()
pointer.move(to: point(center, pointerAngle, 60))
pointer.line(to: point(center, pointerAngle, topRadius - 18))
pointer.lineWidth = 20
pointer.lineCapStyle = .round
color(0xF2F2F2).setStroke()
pointer.stroke()

NSGraphicsContext.restoreGraphicsState()
try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: arguments[1]))
