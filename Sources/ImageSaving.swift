import AppKit
import SwiftUI
import WebKit
import ImageIO
import UniformTypeIdentifiers

@MainActor enum MediaFolder {
    static func key(_ id:UUID?) -> String {
        id.map { "mediaDirectory." + $0.uuidString } ?? "savedImageDirectory"
    }
    static func url(_ id:UUID? = nil) -> URL {
        UserDefaults.standard.url(forKey:key(id)) ?? UserDefaults.standard.url(forKey:key(nil)) ?? .downloadsDirectory
    }
    static func set(_ folder:URL?, for id:UUID?) {
        UserDefaults.standard.set(folder,forKey:key(id))
    }
    static func choose(_ site:Service? = nil) {
        let panel = NSOpenPanel()
        panel.title = site.map { "「\($0.name)」的图片和视频保存文件夹" } ?? "默认图片和视频保存文件夹"
        panel.prompt = "选择文件夹"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = url(site?.id)
        if panel.runModal() == .OK, let folder = panel.url { set(folder,for:site?.id) }
    }
    static func reveal(_ site:Service? = nil) {
        let folder = url(site?.id)
        guard (try? folder.resourceValues(forKeys:[.isDirectoryKey]).isDirectory) == true,
              NSWorkspace.shared.open(folder) else { choose(site); return }
    }
}
struct FolderMenu: View {
    let site:Service
    var body: some View {
        Menu("图片和视频保存位置") {
            Button("设置此网站的文件夹…") { MediaFolder.choose(site) }
            Button("打开保存文件夹") { MediaFolder.reveal(site) }
            Button("恢复使用默认文件夹") { MediaFolder.set(nil,for:site.id) }
        }
    }
}

enum ImageProblem: LocalizedError {
    case missing, invalid, large
    var errorDescription: String? {
        switch self {
        case .missing: return "没有找到图片，请将鼠标移到图片上再试。"
        case .invalid: return "无法获取有效图片，网站可能限制了下载。"
        case .large: return "图片文件或像素尺寸过大，无法快速保存。"
        }
    }
}

enum ImageFile {
    static let limit = 100 * 1024 * 1024
    static func jpeg(_ data:Data) throws -> Data {
        guard data.count <= limit else { throw ImageProblem.large }
        guard let source = CGImageSourceCreateWithData(data as CFData,nil),
              let id = CGImageSourceGetType(source), let type = UTType(id as String),
              type.conforms(to:.image), type != .svg,
              CGImageSourceGetCount(source) > 0,
              let props = CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { throw ImageProblem.invalid }
        if type == .jpeg { return data }
        guard width <= 65535, height <= 65535, width * height <= 100_000_000 else { throw ImageProblem.large }
        let options = [kCGImageSourceCreateThumbnailFromImageAlways:true,
                       kCGImageSourceCreateThumbnailWithTransform:true,
                       kCGImageSourceThumbnailMaxPixelSize:max(width,height)] as CFDictionary
        guard let frame = CGImageSourceCreateThumbnailAtIndex(source,0,options),
              let space = CGColorSpace(name:CGColorSpace.sRGB),
              let ctx = CGContext(data:nil,width:frame.width,height:frame.height,bitsPerComponent:8,
                                  bytesPerRow:0,space:space,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw ImageProblem.invalid }
        let rect = CGRect(x:0,y:0,width:frame.width,height:frame.height)
        ctx.setFillColor(red:1,green:1,blue:1,alpha:1)
        ctx.fill(rect)
        ctx.draw(frame,in:rect)
        let output = NSMutableData()
        guard let image = ctx.makeImage(),
              let target = CGImageDestinationCreateWithData(output,UTType.jpeg.identifier as CFString,1,nil)
        else { throw ImageProblem.invalid }
        CGImageDestinationAddImage(target,image,[kCGImageDestinationLossyCompressionQuality:0.95] as CFDictionary)
        guard CGImageDestinationFinalize(target) else { throw ImageProblem.invalid }
        return output as Data
    }

    static func write(_ input:Data, name:String, folder:URL, stem:String? = nil, staging:Bool = false) throws -> URL {
        guard input.count <= limit else { throw ImageProblem.large }
        // Douyin checks the alpha channel before flattening onto white.
        let data = staging ? input : try jpeg(input)
        let ext = staging ? "tmp" : "jpg"
        let raw = (name as NSString).deletingPathExtension
        let safe = String(raw.unicodeScalars.filter {
            CharacterSet.alphanumerics.contains($0) || " _-".unicodeScalars.contains($0)
        }.prefix(48)).trimmingCharacters(in:.whitespaces)
        if let stem {
            return try MediaSequence.shared.write(stem:stem,ext:ext,folder:folder) {
                try data.write(to:$0,options:.withoutOverwriting)
            }
        }
        let base = safe.isEmpty ? "图片" : safe
        for index in 1...10000 {
            let suffix = index == 1 ? "" : " (\(index))"
            let file = folder.appendingPathComponent(base+suffix+"."+ext)
            do {
                try data.write(to:file,options:.withoutOverwriting)
                return file
            } catch CocoaError.fileWriteFileExists { continue }
        }
        throw CocoaError(.fileWriteFileExists)
    }
}

@MainActor final class ImageWebView: WKWebView {
    var siteID: UUID?
    var mediaFolder: URL { MediaFolder.url(siteID) }
    private var hint: NSTextField?
    private var transfers = [ObjectIdentifier:MediaTransfer]()

    // WebKit can synthesize a menu event whose location is not the original click.
    private var contextPoint: NSPoint?
    // A page-owned context menu can suppress WebKit's willOpenMenu entirely.
    static func usesMediaMenu(_ page:URL?, flags:NSEvent.ModifierFlags) -> Bool {
        guard !flags.contains(.option), let host = page?.host?.lowercased() else { return false }
        return ["douyin.com","xiaohongshu.com","xhslink.com","xhslink.cn"].contains {
            host == $0 || host.hasSuffix("." + $0)
        }
    }
    private func showMediaMenu(_ event:NSEvent) -> Bool {
        let point = convert(event.locationInWindow,from:nil)
        contextPoint = point
        guard Self.usesMediaMenu(url,flags:event.modifierFlags) else { return false }
        contextPoint = nil
        let menu = NSMenu()
        insertMediaItems(into:menu,at:point)
        menu.addItem(.separator())
        let open = menu.addItem(withTitle:"打开保存文件夹",action:#selector(openMediaFolder),keyEquivalent:"")
        open.target = self
        let tip = menu.addItem(withTitle:"⌥ 右键使用网页菜单",action:nil,keyEquivalent:"")
        tip.isEnabled = false
        menu.popUp(positioning:nil,at:point,in:self)
        return true
    }
    @objc private func openMediaFolder() {
        if !NSWorkspace.shared.open(mediaFolder) { status("请重新设置保存文件夹。") }
    }
    override func rightMouseDown(with event:NSEvent) {
        if !showMediaMenu(event) { super.rightMouseDown(with:event) }
    }
    override func mouseDown(with event:NSEvent) {
        contextPoint = nil
        if event.modifierFlags.contains(.control), showMediaMenu(event) { return }
        super.mouseDown(with:event)
    }
    override func willOpenMenu(_ menu:NSMenu, with event:NSEvent) {
        super.willOpenMenu(menu, with:event)
        let point = contextPoint ?? convert(event.locationInWindow,from:nil)
        contextPoint = nil
        insertMediaItems(into:menu,at:point)
    }
    private func insertMediaItems(into menu:NSMenu,at point:NSPoint) {
        guard !menu.items.contains(where: { $0.action == #selector(saveFromMenu(_:)) }) else { return }
        let item = NSMenuItem(title:"保存图片到「\(mediaFolder.lastPathComponent)」",action:#selector(saveFromMenu(_:)),keyEquivalent:"")
        item.target = self
        item.image = NSImage(systemSymbolName:"square.and.arrow.down",accessibilityDescription:nil)
        item.representedObject = NSValue(point:point)
        if menu.numberOfItems > 0 { menu.insertItem(.separator(),at:0) }
        menu.insertItem(item,at:0)
        let video = NSMenuItem(title:"保存视频到「\(mediaFolder.lastPathComponent)」",action:#selector(saveMovieFromMenu(_:)),keyEquivalent:"")
        video.representedObject = NSValue(point:point)
        video.image = NSImage(systemSymbolName:"film",accessibilityDescription:nil)
        video.target = self
        menu.insertItem(video,at:1)
        if isDouyin {
            let capture = NSMenuItem(title:"保存可见画面",action:#selector(captureGallery(_:)),keyEquivalent:"")
            capture.target = self
            capture.representedObject = NSValue(point:point)
            menu.insertItem(capture,at:2)
        }
    }
    @objc private func captureGallery(_ item:NSMenuItem) {
        if let point = (item.representedObject as? NSValue)?.pointValue { saveImage(at:point,capture:true) }
    }
    @objc private func saveFromMenu(_ item:NSMenuItem) {
        if let point = (item.representedObject as? NSValue)?.pointValue { saveImage(at:point) }
    }
    func saveHoveredImage() {
        guard let window else { return }
        saveImage(at:convert(window.mouseLocationOutsideOfEventStream,from:nil))
    }
    func status(_ text:String) {
        hint?.removeFromSuperview()
        let label = NSTextField(labelWithString:"  "+text+"  ")
        label.textColor = .white
        label.font = .systemFont(ofSize:13,weight:.medium)
        label.drawsBackground = true
        label.backgroundColor = .black.withAlphaComponent(0.82)
        label.alignment = .center
        label.lineBreakMode = .byTruncatingMiddle
        label.wantsLayer = true
        label.layer?.cornerRadius = 8
        label.layer?.masksToBounds = true
        label.sizeToFit()
        let width = min(label.frame.width+12,max(bounds.width-20,50))
        label.frame = NSRect(x:(bounds.width-width)/2,y:isFlipped ? 18 : bounds.height-44,width:width,height:24)
        addSubview(label)
        hint = label
        DispatchQueue.main.asyncAfter(deadline:.now()+2.6) { [weak label] in label?.removeFromSuperview() }
    }
    func imageSource(at point:NSPoint) async throws -> URL {
        guard bounds.contains(point) else { throw ImageProblem.missing }
        let script = #"""
        const x = fx * innerWidth, y = fy * innerHeight;
        const elements = document.elementsFromPoint(x,y);
        let src = '';
        for (const el of elements) {
          if (el instanceof HTMLImageElement) { src = el.currentSrc || el.src; break; }
          if (el instanceof HTMLCanvasElement) { src = el.toDataURL(); break; }
          const bg = getComputedStyle(el).backgroundImage.match(/^url\(["']?(.*?)["']?\)$/);
          if (bg) { src = bg[1]; break; }
        }
        if (!src) {
          // Some feeds place a transparent interaction layer over the image.
          for (const el of document.images) {
            const r = el.getBoundingClientRect();
            if (r.left<=x && r.right>x && r.top<=y && r.bottom>y && getComputedStyle(el).visibility==='visible'
                && elements.some(e => e !== document.body && e !== document.documentElement && e.contains(el))) {
              src = el.currentSrc || el.src; break;
            }
          }
        }
        if (src.startsWith('blob:')) {
          const blob = await (await fetch(src)).blob();
          if (blob.size > 104857600) return 'large';
          src = await new Promise((ok,fail) => {
            const reader = new FileReader(); reader.onload=()=>ok(reader.result);
            reader.onerror=()=>fail(reader.error); reader.readAsDataURL(blob);
          });
        }
        return src;
        """#
        let result = try await callAsyncJavaScript(script,arguments:[
            "fx":point.x/bounds.width,"fy":isFlipped ? point.y/bounds.height : 1-point.y/bounds.height
        ],in:nil,contentWorld:.defaultClient)
        if result as? String == "large" { throw ImageProblem.large }
        guard let text = result as? String, let source = URL(string:text),
              ["http","https","data"].contains(source.scheme), source.user == nil, source.password == nil else { throw ImageProblem.missing }
        return source
    }
    func saveImage(at point:NSPoint,capture:Bool = false) {
        let folder = mediaFolder
        Task {
            do {
                let page = url
                let stem = await saveStem(at:point)
                guard page == url else { throw ImageProblem.missing }
                let file: URL
                if isDouyin {
                    if !capture { status("正在保存图片…") }
                    file = try await saveGallery(at:point,folder:folder,capture:capture,stem:stem)
                } else {
                    let source = try await imageSource(at:point)
                    status("正在保存图片…")
                    file = try await storeImage(source,in:folder,stem:stem)
                }
                status("已保存到「\(folder.lastPathComponent)」 · \(file.lastPathComponent)")
            } catch { status(error.localizedDescription) }
        }
    }
    func storeImage(_ source:URL,in folder:URL,stem:String? = nil,staging:Bool = false) async throws -> URL {
        if source.scheme == "data" {
            return try await Task.detached {
                let data = try Data(contentsOf:source)
                return try ImageFile.write(data,name:"图片",folder:folder,stem:stem,staging:staging)
            }.value
        }
        return try await downloadFile(source,in:folder,video:false,stem:stem,staging:staging)
    }
    func downloadFile(_ source:URL,in folder:URL,video:Bool,stem:String? = nil,staging:Bool = false) async throws -> URL {
        guard ["http","https"].contains(source.scheme),source.user == nil,source.password == nil else { throw ImageProblem.invalid }
        var request = URLRequest(url:source)
        if let page = url, let scheme = page.scheme, let host = page.host, ["http","https"].contains(scheme),
           !(scheme == "https" && source.scheme == "http") {
            request.setValue("\(scheme)://\(host)/",forHTTPHeaderField:"Referer")
        }
        return try await withCheckedThrowingContinuation { continuation in
            startDownload(using:request) { [self] download in
                let key = ObjectIdentifier(download)
                let transfer = MediaTransfer(folder:folder,video:video,stem:stem,staging:staging) { result in
                    self.transfers[key] = nil
                    continuation.resume(with:result)
                }
                transfers[key] = transfer
                download.delegate = transfer
            }
        }
    }
}

@MainActor private final class MediaTransfer: NSObject, WKDownloadDelegate {
    let folder: URL
    let stem:String?
    let staging:Bool
    let video:Bool
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var name = ""
    private var finish: ((Result<URL,Error>)->Void)?
    init(folder:URL,video:Bool,stem:String?,staging:Bool,finish:@escaping (Result<URL,Error>)->Void) {
        self.staging = staging
        self.stem = stem
        self.video = video
        self.folder = folder
        self.finish = finish
    }
    private func end(_ result:Result<URL,Error>) {
        try? FileManager.default.removeItem(at:temp)
        let callback = finish
        finish = nil
        callback?(result)
    }
    func download(_ download:WKDownload, decideDestinationUsing response:URLResponse, suggestedFilename:String, completionHandler:@escaping(URL?)->Void) {
        guard video || response.expectedContentLength <= ImageFile.limit else {
            completionHandler(nil); end(.failure(ImageProblem.large)); return
        }
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            completionHandler(nil); end(.failure(ImageProblem.invalid)); return
        }
        name = suggestedFilename
        completionHandler(temp)
    }
    func downloadDidFinish(_ download:WKDownload) {
        Task {
            if video {
                do {
                    let file = try await VideoFile.save(temp,folder:folder,stem:stem)
                    end(.success(file))
                } catch { end(.failure(error)) }
                return
            }
            let result = await Task.detached { [temp,name,folder,stem,staging] in
                Result { try ImageFile.write(Data(contentsOf:temp,options:.mappedIfSafe),name:name,folder:folder,stem:stem,staging:staging) }
            }.value
            end(result)
        }
    }
    func download(_ download:WKDownload,didFailWithError error:Error,resumeData:Data?) { end(.failure(error)) }
}
