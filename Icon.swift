import AppKit
let image=NSImage(size:NSSize(width:1024,height:1024))
image.lockFocus()
func box(_ x:Int,_ y:Int,_ w:Int,_ h:Int,_ r:Int)->NSBezierPath {
    NSBezierPath(roundedRect:NSRect(x:x,y:y,width:w,height:h),xRadius:CGFloat(r),yRadius:CGFloat(r))
}
let base=box(68,68,888,888,202)
NSGradient(starting:NSColor(red:0.3,green:0.76,blue:1,alpha:1),ending:NSColor(red:0.065,green:0.22,blue:0.85,alpha:1))!.draw(in:base,angle:-65)
NSColor.white.withAlphaComponent(0.86).setStroke()
let back=box(393,417,390,301,52);back.lineWidth=42;back.stroke()
let shadow=NSShadow();shadow.shadowBlurRadius=33;shadow.shadowOffset=NSSize(width:0,height:-8);shadow.shadowColor=NSColor.black.withAlphaComponent(0.26);shadow.set()
NSColor.white.setFill();box(208,272,497,369,74).fill()
let tick=NSBezierPath();tick.move(to:NSPoint(x:363,y:455));tick.line(to:NSPoint(x:430,y:391));tick.line(to:NSPoint(x:559,y:528));tick.lineWidth=49;tick.lineCapStyle = .round;tick.lineJoinStyle = .round
NSColor(red:0.08,green:0.4,blue:0.98,alpha:1).setStroke();tick.stroke()
image.unlockFocus()
try FileManager.default.createDirectory(atPath:"Desk.iconset",withIntermediateDirectories:true)
for n in [16,32,128,256,512] {
    for m in [1,2] {
        let b=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:n*m,pixelsHigh:n*m,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState();NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:b)
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(in:NSRect(x:0,y:0,width:n*m,height:n*m));NSGraphicsContext.restoreGraphicsState()
        try b.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"Desk.iconset/icon_\(n)x\(n)"+(m==2 ? "@2x":"")+".png"))
    }
}
