import SwiftUI
import ImageIO
import CryptoKit
import Combine

enum IconLoader {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 15
        return URLSession(configuration: config)
    }()
    static func folder(_ id: UUID) -> URL {
        URL.cachesDirectory.appending(path:"local.yu.QiChuang/SiteIcons/\(id.uuidString)",directoryHint:.isDirectory)
    }
    static func clear(_ id: UUID) { try? FileManager.default.removeItem(at:folder(id)) }
    static func file(_ s: Service) -> URL {
        let hash = SHA256.hash(data:Data(s.address.utf8)).map { String(format:"%02x",$0) }.joined()
        return folder(s.id).appendingPathComponent(hash+".png")
    }
    static func fetch(_ s: Service, links: [URL]) async -> Data? {
        let path = file(s)
        if let date = try? path.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate,
           date.timeIntervalSinceNow > -604800, let data = try? Data(contentsOf:path) { return data }
        var seen = Set<URL>()
        let root = s.url
        let candidates = links + ["/favicon.ico","/apple-touch-icon.png"].compactMap { URL(string:$0,relativeTo:root)?.absoluteURL }
        for url in candidates where seen.insert(url).inserted {
            guard !Task.isCancelled else { return nil }
            guard url.user == nil, url.password == nil,
                  url.scheme == "https" || (url.scheme == "http" && url.host == root.host && root.scheme == "http") else { continue }
            guard let png = try? await download(url), !Task.isCancelled else { continue }
            try? FileManager.default.createDirectory(at:folder(s.id),withIntermediateDirectories:true)
            try? png.write(to:path,options:.atomic)
            return png
        }
        return nil
    }
    private static func download(_ url: URL) async throws -> Data? {
        var req = URLRequest(url:url)
        req.setValue("image/*",forHTTPHeaderField:"Accept")
        let (bytes,response) = try await session.bytes(for:req)
        let limit = 2_097_152
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              response.expectedContentLength <= limit, response.mimeType != "text/html" else { return nil }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { return nil }
            data.append(byte)
        }
        guard let src = CGImageSourceCreateWithData(data as CFData,nil) else { return nil }
        let options: [CFString:Any] = [kCGImageSourceCreateThumbnailFromImageAlways:true,
                                       kCGImageSourceThumbnailMaxPixelSize:96]
        guard let image = CGImageSourceCreateThumbnailAtIndex(src,0,options as CFDictionary),
              image.width >= 8, image.height >= 8 else { return nil }
        return NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:])
    }
}

struct SiteIcon: View {
    let s: Service
    let browser: Browser?
    @State private var image: NSImage?
    @State private var links = [URL]()
    var body: some View {
        Group {
            if let image {
                Image(nsImage:image).resizable().interpolation(.high).scaledToFit()
                    .frame(width:27,height:27).background(.white)
                    .clipShape(RoundedRectangle(cornerRadius:7,style:.continuous))
            } else { Badge(s:s,size:27) }
        }
        .onReceive(browser?.$icons.eraseToAnyPublisher() ?? Just([]).eraseToAnyPublisher()) { value in
            if links != value { links = value }
        }
        .task(id:[s.url]+links) {
            image = NSImage(contentsOf:IconLoader.file(s))
            if let data = await IconLoader.fetch(s,links:links), !Task.isCancelled { image = NSImage(data:data) }
        }
    }
}
