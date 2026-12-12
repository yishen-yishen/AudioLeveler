import AppKit

// Run from the repository root. Draw each size at its final resolution.
let directory = URL(fileURLWithPath: "build/AudioLeveler.iconset")
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
func color(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16)/255, green: CGFloat((hex >> 8) & 255)/255,
            blue: CGFloat(hex & 255)/255, alpha: alpha)
}
for points in [16,32,128,256,512] {
    for scale in [1,2] {
        let n = points*scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                   isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        let context = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.current = context
        let cg = context.cgContext
        cg.scaleBy(x: CGFloat(n)/1024, y: CGFloat(n)/1024)
        let base = NSBezierPath(roundedRect: NSRect(x: 100,y: 100,width: 824,height: 824), xRadius: 190,yRadius: 190)
        cg.saveGState()
        cg.setShadow(offset: CGSize(width: 0,height: -15), blur: 26, color: color(0x001731,0.3).cgColor)
        color(0x09204A).setFill()
        base.fill()
        cg.restoreGState()
        NSGradient(colors: [color(0x143264),color(0x0756BF),color(0x0A92D6)])!.draw(in: base,angle: 65)
        base.lineWidth = 5
        color(0xFFFFFF,0.2).setStroke()
        base.stroke()
        let heights: [CGFloat] = [132,312,506,310,148]
        for (i,h) in heights.enumerated() {
            let x = CGFloat(276+i*118)
            let path = NSBezierPath(roundedRect: NSRect(x:x-39, y:512-h/2, width:78, height:h),xRadius:39,yRadius:39)
            NSGradient(colors: [color(0x79F5E8),color(0xFFFFFF)])!.draw(in:path,angle:90)
        }
        // Two level marks bracket the central waveform.
        for x in [232,642] {
            color(0x8AFFE9).setFill()
            NSBezierPath(roundedRect: NSRect(x:x,y:723,width:150,height:38), xRadius:19,yRadius:19).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(points)x\(points)" + (scale == 2 ? "@2x" : "") + ".png"
        try rep.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent(name))
    }
}
