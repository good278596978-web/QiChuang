import AppKit
let dir = URL(fileURLWithPath:"Habitat.iconset")
try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
for n in [16,32,128,256,512] {
 for scale in 1...2 {
    let px = n*scale
    let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:px,pixelsHigh:px,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:rep)
    let c = NSGraphicsContext.current!.cgContext
    c.scaleBy(x:CGFloat(px)/1024,y:CGFloat(px)/1024)
    let r = NSBezierPath(roundedRect:NSRect(x:90,y:90,width:844,height:844),xRadius:198,yRadius:198)
    c.saveGState()
    c.setShadow(offset:CGSize(width:0,height:-12),blur:25,color:NSColor.black.withAlphaComponent(0.32).cgColor)
    r.fill()
    c.restoreGState()
    let deep = NSColor(srgbRed:0.015,green:0.46,blue:0.46,alpha:1)
    let mint = NSColor(srgbRed:0.07,green:0.74,blue:0.63,alpha:1)
    NSGradient(starting:deep,ending:mint)!.draw(in:r,angle:90)

    // Align the frame and sidebar to device pixels at small Dock sizes.
    let unit = 1024 / CGFloat(px)
    let stroke = px <= 64 ? (62 / unit).rounded() * unit : 60
    let frame = NSBezierPath(roundedRect:NSRect(x:224,y:280,width:576,height:464),
                             xRadius:110,yRadius:110)
    frame.lineWidth = stroke
    NSColor.white.setStroke()
    frame.stroke()
    let divider = NSBezierPath()
    let x = ((410 - stroke/2) / unit).rounded() * unit + stroke/2
    divider.move(to:NSPoint(x:x,y:280))
    divider.line(to:NSPoint(x:x,y:744))
    divider.lineWidth = stroke
    divider.stroke()
    NSGraphicsContext.current = nil
    try rep.representation(using:.png,properties:[:])!.write(to:dir.appendingPathComponent("icon_\(n)x\(n)\(scale == 2 ? "@2x" : "").png"))
 }
}
