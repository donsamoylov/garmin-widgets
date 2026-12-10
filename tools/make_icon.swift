import AppKit
// Значок Garmin Widgets: темная плашка и график — зеленая полоса нормы, белая линия, точки по цвету зоны.
// Нарисован с нуля, логотип Garmin не используется.
//   swift tools/make_icon.swift <папка .iconset>
let out = CommandLine.arguments[1]

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: a)
}
let space = CGColorSpace(name: CGColorSpace.sRGB)!
// Точки линии в долях поля графика (x слева направо, y снизу вверх) и цвет каждой.
let points: [(CGFloat, CGFloat, UInt32)] = [
    (0.00, 0.24, 0xFFC21A), (0.20, 0.50, 0x3CCB6C), (0.40, 0.42, 0x3CCB6C),
    (0.60, 0.86, 0xFFFFFF), (0.80, 0.56, 0x3CCB6C), (1.00, 0.66, 0x3CCB6C),
]

for (size, name) in [(16,"16x16"),(32,"16x16@2x"),(32,"32x32"),(64,"32x32@2x"),(128,"128x128"),(256,"128x128@2x"),(256,"256x256"),(512,"256x256@2x"),(512,"512x512"),(1024,"512x512@2x")] {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext

    // Плашка по сетке значков macOS: тело 824/1024, скругление ≈ 22,5 %.
    let inset = s * 100 / 1024
    let body = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let plate = CGPath(roundedRect: body, cornerWidth: body.width * 0.225, cornerHeight: body.width * 0.225, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.01), blur: s * 0.02, color: rgb(0x000000, 0.35))
    ctx.addPath(plate); ctx.setFillColor(rgb(0x15161A)); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(plate); ctx.clip()
    let shade = CGGradient(colorsSpace: space, colors: [rgb(0x2A2C33), rgb(0x121317)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(shade, start: CGPoint(x: 0, y: body.maxY), end: CGPoint(x: 0, y: body.minY), options: [])

    // Поле графика и зоны: красная снизу, желтая, зеленая полоса нормы, желтая сверху.
    let field = body.insetBy(dx: body.width * 0.17, dy: body.height * 0.2)
    func y(_ v: CGFloat) -> CGFloat { field.minY + field.height * v }
    for (from, to, color, alpha) in [(-0.4, 0.14, 0xF0483E, 0.26), (0.14, 0.34, 0xFFC21A, 0.20),
                                     (0.34, 0.74, 0x3CCB6C, 0.34)] as [(CGFloat, CGFloat, UInt32, CGFloat)] {
        ctx.setFillColor(rgb(color, alpha))
        ctx.fill(CGRect(x: body.minX, y: y(from), width: body.width, height: y(to) - y(from)))
    }

    // Линия и точки. На мелких размерах точки не рисуем: сливаются.
    let line = CGMutablePath()
    let spots = points.map { CGPoint(x: field.minX + field.width * $0.0, y: y($0.1)) }
    line.move(to: spots[0])
    for i in 1..<spots.count {
        let a = spots[i - 1], b = spots[i], mid = (a.x + b.x) / 2
        line.addCurve(to: b, control1: CGPoint(x: mid, y: a.y), control2: CGPoint(x: mid, y: b.y))
    }
    ctx.addPath(line)
    ctx.setStrokeColor(rgb(0xFFFFFF)); ctx.setLineWidth(max(s * 0.034, 1.4)); ctx.setLineCap(.round); ctx.setLineJoin(.round)
    ctx.strokePath()
    if size >= 64 {
        for (i, spot) in spots.enumerated() {
            let r = s * 0.04
            ctx.setFillColor(rgb(0x15161A)); ctx.fillEllipse(in: CGRect(x: spot.x - r * 1.28, y: spot.y - r * 1.28, width: r * 2.56, height: r * 2.56))
            ctx.setFillColor(rgb(points[i].2)); ctx.fillEllipse(in: CGRect(x: spot.x - r, y: spot.y - r, width: r * 2, height: r * 2))
        }
    }
    ctx.restoreGState()
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/icon_\(name).png"))
}
