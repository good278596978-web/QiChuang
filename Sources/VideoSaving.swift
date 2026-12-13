import AppKit
import AVFoundation
import WebKit
import JavaScriptCore

enum MovieError: LocalizedError {
    case missing, stream, invalid, unavailable
    var errorDescription: String? {
        switch self {
        case .missing: return "请先播放视频，把鼠标移到视频上再试。"
        case .stream: return "没有可直接保存的视频文件，暂不支持此分段流或受保护内容。"
        case .invalid: return "未取得完整的视频文件，请检查网站的下载限制。"
        case .unavailable: return "未找到公开 MP4，请打开对应的 X 帖子后重试。"
        }
    }
}

enum VideoFile {
    static func save(_ temp:URL,folder:URL,stem:String? = nil) async throws -> URL {
        let handle = try FileHandle(forReadingFrom:temp)
        let header = try handle.read(upToCount:32) ?? Data()
        try handle.close()
        guard header.count >= 12 else { throw MovieError.invalid }
        let ext:String
        if header.starts(with:[0x1a,0x45,0xdf,0xa3]) { ext = "webm" }
        else if String(decoding:header[4..<8],as:UTF8.self) == "ftyp" {
            ext = String(decoding:header[8..<12],as:UTF8.self) == "qt  " ? "mov" : "mp4"
        } else { throw MovieError.invalid }
        let local = temp.appendingPathExtension(ext)
        try FileManager.default.moveItem(at:temp,to:local)
        defer { try? FileManager.default.removeItem(at:local) }
        let asset = AVURLAsset(url:local)
        guard let tracks = try? await asset.loadTracks(withMediaType:.video), !tracks.isEmpty else {
            throw MovieError.invalid
        }
        if let stem {
            return try MediaSequence.shared.write(stem:stem,ext:ext,folder:folder) {
                try FileManager.default.moveItem(at:local,to:$0)
            }
        }
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier:"en_US_POSIX")
        stamp.dateFormat = "yyyyMMdd-HHmmss"
        let base = "视频-" + stamp.string(from:Date())
        for i in 1...10000 {
            let suffix = i == 1 ? "" : " (\(i))"
            let dest = folder.appendingPathComponent(base+suffix+"."+ext)
            do {
                try FileManager.default.moveItem(at:local,to:dest)
                return dest
            } catch CocoaError.fileWriteFileExists { continue }
        }
        throw CocoaError(.fileWriteFileExists)
    }
}

enum PublicXVideo {
    static func supports(_ host:String?) -> Bool {
        guard let host else { return false }
        return ["x.com","twitter.com"].contains { host == $0 || host.hasSuffix("."+$0) }
    }
    static func select(_ data:Data, index:Int, poster:String) throws -> URL {
        guard let post = try JSONSerialization.jsonObject(with:data) as? [String:Any],
              let details = post["mediaDetails"] as? [[String:Any]] else { throw MovieError.unavailable }
        let movies = details.filter { $0["video_info"] != nil }
        let match = movies.first { media in
            guard let image = media["media_url_https"] as? String, let url = URL(string:image),
                  let path = URL(string:poster)?.path, !path.isEmpty else { return false }
            return path == url.path || path == url.deletingPathExtension().path
        }
        guard let movie = match ?? (movies.indices.contains(index) ? movies[index] : nil),
              let info = movie["video_info"] as? [String:Any],
              let variants = info["variants"] as? [[String:Any]] else { throw MovieError.unavailable }
        let choices = variants.compactMap { variant -> (Int,URL)? in
            guard variant["content_type"] as? String == "video/mp4",
                  let text = variant["url"] as? String, let url = URL(string:text),
                  url.scheme == "https",url.host == "video.twimg.com",url.port == nil,
                  url.user == nil,url.password == nil else { return nil }
            return (variant["bitrate"] as? Int ?? 0,url)
        }
        guard let best = choices.max(by:{ $0.0 < $1.0 }) else { throw MovieError.unavailable }
        return best.1
    }
    // Only public embed metadata. No account cookies or third-party download service.
    static func resolve(id:String,index:Int,poster:String) async throws -> URL {
        guard id.wholeMatch(of:/[0-9]{1,22}/) != nil, let n = Double(id),
              let context = JSContext() else { throw MovieError.unavailable }
        context.setObject(n,forKeyedSubscript:"post" as NSString)
        guard let key = context.evaluateScript("(post/1e15*Math.PI).toString(36).replace(/[.0]/g,'')")?.toString(),
              let endpoint = URL(string:"https://cdn.syndication.twimg.com/tweet-result?id=\(id)&lang=en&token=\(key)") else { throw MovieError.unavailable }
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 15
        let session = URLSession(configuration:config)
        defer { session.finishTasksAndInvalidate() }
        let (data,response) = try await session.data(from:endpoint)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw MovieError.unavailable }
        return try select(data,index:index,poster:poster)
    }
}

extension ImageWebView {
    @objc func saveMovieFromMenu(_ item:NSMenuItem) {
        if let point = (item.representedObject as? NSValue)?.pointValue { saveVideo(at:point) }
    }
    func saveHoveredVideo() {
        guard let window else { return }
        saveVideo(at:convert(window.mouseLocationOutsideOfEventStream,from:nil))
    }
    func saveVideo(at point:NSPoint) {
        let folder = mediaFolder
        Task {
            do {
                let page = url
                let stem = await saveStem(at:point)
                guard url == page else { throw MovieError.missing }
                status("正在获取视频…")
                let source = try await videoSource(at:point)
                status("正在保存视频，请保持网站打开…")
                let file = try await downloadFile(source,in:folder,video:true,stem:stem)
                status("已保存到「\(folder.lastPathComponent)」 · \(file.lastPathComponent)")
            } catch { status(error.localizedDescription) }
        }
    }
    func videoSource(at point:NSPoint) async throws -> URL {
        guard bounds.contains(point) else { throw MovieError.missing }
        let page = url
        let script = #"""
        const x = fx * innerWidth, y = fy * innerHeight;
        const hits = document.elementsFromPoint(x,y);
        const video = hits.find(el=>el.tagName==='VIDEO') || [...document.querySelectorAll('video')].find(v=>{
          const r = v.getBoundingClientRect(), css = getComputedStyle(v);
          return x>=r.left && x<r.right && y>=r.top && y<r.bottom && css.visibility==='visible' &&
              css.opacity!=='0' && hits.some(el=>el!==document.body && el!==document.documentElement && el.contains(v));
        });
        if (!video) return null;
        const article = video.closest('article,[data-testid="tweet"]');
        const url = article?.querySelector('time')?.closest('a')?.href ||
            article?.querySelector('a[href*="/status/"]')?.href || location.href;
        const post = new URL(url).pathname.match(/\/status\/(\d+)(?:\/video\/(\d+))?/);
        const idx = article ? [...article.querySelectorAll('video')].indexOf(video) : 0;
        return {src:video.currentSrc||video.src||video.querySelector('source')?.src||'',
                id:post?.[1]||'', poster:video.poster||'',index:post?.[2] ? Number(post[2])-1 : Math.max(0,idx)};
        """#
        let result = try await callAsyncJavaScript(script,arguments:[
            "fx":point.x/bounds.width,"fy":isFlipped ? point.y/bounds.height : 1-point.y/bounds.height
        ],in:nil,contentWorld:.defaultClient)
        guard page == url, let item = result as? [String:Any] else { throw MovieError.missing }
        if let text = item["src"] as? String, let source = URL(string:text),
           ["http","https"].contains(source.scheme), !["m3u8","mpd","m4s"].contains(source.pathExtension.lowercased()) {
            return source
        }
        if PublicXVideo.supports(page?.host),let id = item["id"] as? String,!id.isEmpty {
            return try await PublicXVideo.resolve(id:id,index:item["index"] as? Int ?? 0,poster:item["poster"] as? String ?? "")
        }
        throw MovieError.stream
    }
}
