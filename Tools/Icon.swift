import AppKit
let root = URL(filePath: CommandLine.arguments[1])
for size in [16,32,128,256,512] {
    for scale in [1,2] {
        let px = size * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:px,pixelsHigh:px,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:rep)
        NSGraphicsContext.current!.cgContext.scaleBy(x:CGFloat(px)/1024,y:CGFloat(px)/1024)
        let tile = NSBezierPath(roundedRect:NSRect(x:100,y:100,width:824,height:824),xRadius:190,yRadius:190)
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.24)
        shadow.shadowBlurRadius = 0.024 * CGFloat(px)
        shadow.shadowOffset = CGSize(width:0,height: -0.014 * CGFloat(px))
        NSGraphicsContext.saveGraphicsState()
        shadow.set()
        NSColor.systemBlue.setFill()
        tile.fill()
        NSGraphicsContext.restoreGraphicsState()
        let top = NSColor(srgbRed:0.08,green:0.77,blue:1,alpha:1)
        let bottom = NSColor(srgbRed:0.07,green:0.18,blue:0.82,alpha:1)
        NSGradient(starting:bottom,ending:top)!.draw(in:tile,angle:65)
        tile.addClip()
        let wave = NSBezierPath()
        wave.move(to:.init(x:30,y:374))
        wave.curve(to:.init(x:990,y:485),controlPoint1:.init(x:365,y:560),controlPoint2:.init(x:578,y:155))
        wave.line(to:.init(x:982,y:48)); wave.line(to:.init(x:32,y:45));wave.close()
        NSColor(srgbRed:0.04,green:0.12,blue:0.63,alpha:0.36).setFill()
        wave.fill()
        let arrow = NSBezierPath()
        arrow.move(to:.init(x:512,y:756));arrow.line(to:.init(x:512,y:395))
        arrow.move(to:.init(x:338,y:548));arrow.line(to:.init(x:512,y:374));arrow.line(to:.init(x:686,y:548))
        arrow.lineWidth = 90; arrow.lineCapStyle = .round; arrow.lineJoinStyle = .round
        NSColor.white.setStroke(); arrow.stroke()
        let base = NSBezierPath(roundedRect:NSRect(x:270,y:219,width:484,height:69),xRadius:35,yRadius:35)
        NSColor(srgbRed:0.44,green:0.94,blue:1,alpha:1).setFill();base.fill()
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(size)x\(size)" + (scale==2 ? "@2x" : "") + ".png"
        try rep.representation(using:.png,properties:[:])!.write(to:root.appending(path:name))
    }
}
