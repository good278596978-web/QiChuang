import AppKit
import WebKit
import ImageIO

enum GalleryError: LocalizedError {
    case blank, unavailable
    var errorDescription:String? {
        switch self {
        case .blank: return "检测到黑屏或透明图片，未写入文件。"
        case .unavailable: return "未找到有效原图，请右键选择「保存可见画面」。"
        }
    }
}

enum GalleryCheck {
    // Inspect a small decoded copy before converting to JPEG.
    static func validate(_ url:URL) throws {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways:true,
                       kCGImageSourceThumbnailMaxPixelSize:128] as CFDictionary
        guard let src = CGImageSourceCreateWithURL(url as CFURL,nil),
              let thumb = CGImageSourceCreateThumbnailAtIndex(src,0,options) else { throw ImageProblem.invalid }
        let w = thumb.width, h = thumb.height
        guard w > 1, h > 1 else { throw GalleryError.blank }
        let format = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let ctx = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,
                                  space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:format),
              let memory = ctx.data else { throw ImageProblem.invalid }
        ctx.draw(thumb,in:CGRect(x:0,y:0,width:w,height:h))
        let pixels = memory.assumingMemoryBound(to:UInt8.self)
        for i in stride(from:0,to:w*h*4,by:4) {
            if max(pixels[i],pixels[i+1],pixels[i+2]) > 3 { return }
        }
        throw GalleryError.blank
    }

    static func commit(_ input:URL,folder:URL,stem:String? = nil) throws -> URL {
        try validate(input)
        return try ImageFile.write(Data(contentsOf:input,options:.mappedIfSafe),
                                   name:input.lastPathComponent,folder:folder,stem:stem)
    }
}

extension ImageWebView {
    var isDouyin:Bool {
        guard let host = url?.host?.lowercased() else { return false }
        return host == "douyin.com" || host.hasSuffix(".douyin.com")
    }

    // Only inspect layers on an explicit save. Ignore non-visible carousel slides.
    private static let galleryScript = #"""
    const x = fx * innerWidth, y = fy * innerHeight;
    const hits = document.elementsFromPoint(x,y);
    const found = [], seen = new Set();
    function consider(el) {
      if (seen.has(el)) return;
      seen.add(el);
      const r = el.getBoundingClientRect();
      if (r.left>x || r.right<=x || r.top>y || r.bottom<=y || r.width<2 || r.height<2) return;
      let weight = hits.includes(el) ? 12 : 0;
      for (let p=el;p && p!==document.body;p=p.parentElement) {
        const s = getComputedStyle(p);
        if (s.display==='none' || s.visibility==='hidden' || Number(s.opacity)<0.02 || p.inert) return;
        if (p.getAttribute('aria-hidden')==='true' && p.matches('[class*="slide"]')) return;
        if (s.filter.includes('blur(')) weight-=150;
        if (p.matches('.swiper-slide-active,.slick-current,[data-active="true"]')) weight+=25;
        if (p!==el && /(hidden|clip|scroll|auto)/.test(s.overflow)) {
          const b=p.getBoundingClientRect();
          if (b.left>x || b.right<=x || b.top>y || b.bottom<=y) return;
        }
      }
      const add=(src,priority)=>found.push({el,src,priority:priority+weight,r});
      if (el instanceof HTMLImageElement && el.complete && el.naturalWidth>1 && el.naturalHeight>1) {
        add(el.currentSrc || el.src,100);
      } else if (el instanceof HTMLCanvasElement) {
        add('',30);
      } else if (el instanceof HTMLVideoElement) {
        add('',0);
      }
      const css=getComputedStyle(el).backgroundImage;
      const bg=css.match(/url\(["']?([^"']+?)["']?\)/);
      if (bg) add(bg[1],60);
    }
    hits.forEach(consider);
    document.querySelectorAll('img,canvas,video,[style*="background"]').forEach(consider);
    found.sort((a,b)=>b.priority-a.priority);
    if (capture) {
      const chosen = found[0];
      if (!chosen) return null;
      const r=chosen.r;
      let left=Math.max(0,r.left),right=Math.min(innerWidth,r.right);
      let top=Math.max(0,r.top),bottom=Math.min(innerHeight,r.bottom);
      const el=chosen.el;
      const iw=el.naturalWidth||el.videoWidth, ih=el.naturalHeight||el.videoHeight;
      if (iw && ih && getComputedStyle(el).objectFit==='contain') {
        const scale=Math.min(r.width/iw,r.height/ih);
        const dx=(r.width-iw*scale)/2,dy=(r.height-ih*scale)/2;
        left=Math.max(left,r.left+dx);right=Math.min(right,r.right-dx);
        top=Math.max(top,r.top+dy);bottom=Math.min(bottom,r.bottom-dy);
      }
      return [left/innerWidth,top/innerHeight,(right-left)/innerWidth,(bottom-top)/innerHeight];
    }
    const sources=[];
    for (const item of found) {
      if (sources.length>=6) break;
      try {
        let src=item.src;
        if (item.el instanceof HTMLCanvasElement && !src) {
          const c=document.createElement('canvas'); c.width=c.height=48;
          const ctx=c.getContext('2d'); ctx.drawImage(item.el,0,0,48,48);
          if (!ctx.getImageData(0,0,48,48).data.some((v,i)=>i%4!==3 && v>3)) continue;
          src=item.el.toDataURL();
        }
        if (src.startsWith('blob:')) {
          const blob=await (await fetch(src)).blob();
          if (blob.size>104857600) continue;
          src=await new Promise((resolve,reject)=>{
            const reader=new FileReader(); reader.onload=()=>resolve(reader.result);
            reader.onerror=reject; reader.readAsDataURL(blob);
          });
        }
        if (/^(https?:|data:image\/)/i.test(src) && !sources.includes(src)) sources.push(src);
      } catch (_) {}
    }
    return sources;
    """#

    func saveGallery(at point:NSPoint, folder:URL, capture:Bool,stem:String? = nil) async throws -> URL {
        guard bounds.contains(point) else { throw ImageProblem.missing }
        let page = url
        let value = try await callAsyncJavaScript(Self.galleryScript,arguments:[
            "fx":point.x/bounds.width,"fy":isFlipped ? point.y/bounds.height : 1-point.y/bounds.height,
            "capture":capture
        ],in:nil,contentWorld:.defaultClient)
        guard url == page else { throw GalleryError.unavailable }
        let staging = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:staging,withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at:staging) }
        if capture {
            guard let rect = value as? [Double],rect.count == 4 else { throw ImageProblem.missing }
            let config = WKSnapshotConfiguration()
            config.rect = CGRect(x:rect[0]*bounds.width,y:(isFlipped ? rect[1] : 1-rect[1]-rect[3])*bounds.height,
                                 width:rect[2]*bounds.width,height:rect[3]*bounds.height).intersection(bounds)
            guard config.rect.width>1,config.rect.height>1 else { throw ImageProblem.missing }
            let snapshot = try await takeSnapshot(configuration:config)
            guard let bytes = snapshot.tiffRepresentation, let rep = NSBitmapImageRep(data:bytes),
                  let png = rep.representation(using:.png,properties:[:]) else { throw ImageProblem.invalid }
            return try await Task.detached {
                let file = try ImageFile.write(png,name:"抖音画面",folder:staging,staging:true)
                return try GalleryCheck.commit(file,folder:folder,stem:stem)
            }.value
        }
        for text in value as? [String] ?? [] {
            guard let src = URL(string:text), let file = try? await storeImage(src,in:staging,staging:true) else { continue }
            do { return try await Task.detached { try GalleryCheck.commit(file,folder:folder,stem:stem) }.value }
            catch is GalleryError { continue }
            catch is ImageProblem { continue }
        }
        throw GalleryError.unavailable
    }
}
