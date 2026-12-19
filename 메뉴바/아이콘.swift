// 앱 아이콘을 그려 iconset 폴더에 저장한다. 사용법: swift 아이콘.swift 결과.iconset
import AppKit

func color(_ h: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1)
}

func draw() {   // 1024 x 1024 기준
    let box = NSRect(x: 100, y: 100, width: 824, height: 824)
    let body = NSBezierPath(roundedRect: box, xRadius: 186, yRadius: 186)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow(); shadow.shadowOffset = NSSize(width: 0, height: -10); shadow.shadowBlurRadius = 24
    shadow.shadowColor = .black.withAlphaComponent(0.3); shadow.set()
    color(0xF6F1EC).setFill(); body.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: color(0xFFFDFB), ending: color(0xEFE6DE))!.draw(in: body, angle: -90)

    // 세 AI의 색이 이어지는 고리
    let c = NSPoint(x: 512, y: 512)
    for (i, h) in [0xD9704C, 0x1E9C76, 0x4C78E8].enumerated() as EnumeratedSequence<[UInt32]> {
        let start = 90 - CGFloat(i) * 120 - 16, arc = NSBezierPath()
        arc.appendArc(withCenter: c, radius: 236, startAngle: start, endAngle: start - 88, clockwise: true)
        arc.lineWidth = 92; arc.lineCapStyle = .round; color(h).setStroke(); arc.stroke()
    }
    color(0x3A302A).setFill(); NSBezierPath(ovalIn: NSRect(x: 452, y: 452, width: 120, height: 120)).fill()
}

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for points in [128, 256, 512] {   // 작은 크기는 맥이 줄여 쓴다(따로 넣으면 회색 테두리가 생김)
    for scale in [1, 2] {
        let px = points * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let t = NSAffineTransform(); t.scale(by: CGFloat(px) / 1024); t.concat()
        draw()
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name))
    }
}
