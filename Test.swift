import WebKit
import SwiftUI
@main struct Test {
    @MainActor static func main() async throws {
        setbuf(stdout,nil)
        _ = NSApplication.shared
        let key = "local.QiChuang.test.\(UUID())"
        let d = UserDefaults(suiteName:key)!
        defer { d.removePersistentDomain(forName:key) }
        precondition(Service.parse("javascript:alert(1)") == nil)
        precondition(Service.parse(" example.com ")?.host == "example.com")
        precondition(ImageWebView.usesMediaMenu(URL(string:"https://www.douyin.com/note/1"),flags:[]))
        precondition(ImageWebView.usesMediaMenu(URL(string:"https://douyin.com"),flags:[.control]))
        precondition(!ImageWebView.usesMediaMenu(URL(string:"https://www.douyin.com"),flags:[.option]))
        precondition(!ImageWebView.usesMediaMenu(URL(string:"https://notdouyin.com"),flags:[]))
        precondition(ImageWebView.usesMediaMenu(URL(string:"https://www.xiaohongshu.com/explore"),flags:[]))
        precondition(!ImageWebView.usesMediaMenu(URL(string:"https://www.xiaohongshu.com"),flags:[.option]))
        precondition(!ImageWebView.usesMediaMenu(URL(string:"https://xiaohongshu.com.example.org"),flags:[]))
        for (mime,name,isImage) in [("image/webp","sample",true),("application/octet-stream","sample.png",true),("video/mp4","sample.mp4",false),("application/pdf","sample.pdf",false)] {
            let response = URLResponse(url:URL(string:"https://example.com")!,mimeType:mime,expectedContentLength:0,textEncodingName:nil)
            precondition(Browser.isImageDownload(response,name:name) == isImage)
        }
        let a = Service(name:"A",address:"http://127.0.0.1:18637/")
        let b = Service(name:"B",address:a.address)
        let icon = await IconLoader.fetch(a,links:[])
        precondition(icon.flatMap(NSImage.init(data:)) != nil)
        precondition(NSImage(contentsOf:IconLoader.file(a)) != nil && !FileManager.default.fileExists(atPath:IconLoader.file(b).path))
        IconLoader.clear(a.id)
        do {
            let store = Store(d)
            var alerts = [UUID]()
            store.alertHandler = { alerts.append($0.id) }
            store.save(a)
            store.add(a)
            precondition(store.editor?.name == "A 2" && store.editor?.id != a.id)
            store.save(b)
            store.select(a)
            store.move(a,1)
            store.zoom(0.1)
            let x = store.pages[a.id]!.view
            let y = store.pages[b.id]!.view
            x.frame = NSRect(x:0,y:0,width:600,height:400)
            for _ in 0..<100 {
                if x.title == "(7) Local" && y.title == x.title { break }
                try await Task.sleep(for:.milliseconds(100))
            }
            print("loading",x.title ?? "-",y.title ?? "-",store.pages[a.id]?.error ?? "-")
            precondition(x.title == "(7) Local" && y.title == x.title)
            _ = try await x.evaluateJavaScript("document.cookie='user=A;max-age=3600';localStorage.setItem('test','A');true")
            _ = try await y.evaluateJavaScript("document.cookie='user=B;max-age=3600';localStorage.setItem('test','B');true")
            let js = "document.cookie + '/' + localStorage.getItem('test')"
            let one = try await x.evaluateJavaScript(js) as? String
            let two = try await y.evaluateJavaScript(js) as? String
            print(one ?? "-",two ?? "-")
            precondition(one == "user=A/A" && two == "user=B/B")
            precondition(store.pages[a.id]?.count == "7")
            func change(_ page: WKWebView, _ id: String, _ value: String) async throws {
                _ = try await page.evaluateJavaScript("document.getElementById('\(id)').textContent='\(value)'")
                try await Task.sleep(for:.milliseconds(850))
            }
            try await change(x,"activity","3")
            precondition(alerts.isEmpty && store.pages[a.id]?.messages == 0)
            try await change(x,"dm","1")
            precondition(alerts == [a.id] && NSApp.dockTile.badgeLabel != nil)
            try await change(x,"dm","1")
            precondition(alerts == [a.id])
            try await change(y,"dm","2")
            precondition(alerts == [a.id,b.id])
            try await change(x,"dm","")
            precondition(NSApp.dockTile.badgeLabel != nil)
            try await change(y,"dm","")
            precondition(NSApp.dockTile.badgeLabel == nil)
            _ = try await x.evaluateJavaScript("document.querySelector('#dm').style.cssText='display:inline-block;background:red;width:8px;height:8px;border-radius:50%'")
            try await Task.sleep(for:.milliseconds(900))
            precondition(alerts == [a.id,b.id,a.id])
            _ = try await x.evaluateJavaScript("document.querySelector('#dm').style.display='none'")
            try await Task.sleep(for:.milliseconds(900))
            precondition(NSApp.dockTile.badgeLabel == nil)
            print("Inbox checks passed")
            let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            defer { try? FileManager.default.removeItem(at:folder) }
            let source = try await x.imageSource(at:NSPoint(x:300,y:200))
            print("image source",source)
            let first = try await x.storeImage(source,in:folder)
            let second = try await x.storeImage(source,in:folder)
            let data = try Data(contentsOf:first)
            precondition(first != second && NSImage(data:data) != nil)
            let same = try Data(contentsOf:second)
            precondition(data == same)
            let encoded = URL(string:"data:image/jpeg;base64,"+data.base64EncodedString())!
            let third = try await x.storeImage(encoded,in:folder)
            precondition(NSImage(contentsOf:third) != nil)
            precondition(first.pathExtension == "jpg" && data.starts(with:[0xff,0xd8,0xff]))
            precondition(FileManager.default.contentsEqual(atPath:first.path,andPath:third.path))
            guard let bitmap = NSBitmapImageRep(data:data) else { fatalError() }
            precondition(bitmap.pixelsWide == 64 && bitmap.pixelsHigh == 64)
            precondition((bitmap.colorAt(x:0,y:0)?.brightnessComponent ?? 0) > 0.9)
            let webp = Data(base64Encoded:"UklGRiIAAABXRUJQVlA4IBYAAAAwAQCdASoBAAEADsD+JaQAA3AAAAAA")!
            let converted = try ImageFile.write(webp,name:"test.webp",folder:folder)
            let convertedData = try Data(contentsOf:converted)
            precondition(converted.lastPathComponent == "test.jpg" && convertedData.starts(with:[0xff,0xd8,0xff]))
            print("JPEG conversion, white background, dimensions and passthrough passed")
            print("image tests", first.lastPathComponent,second.lastPathComponent,third.lastPathComponent)
            let fixtureView = ImageWebView(frame:NSRect(x:0,y:0,width:600,height:400))
            let fixtures:[(String,String,String?)] = [
                ("www.douyin.com/","<div class='discover-video-card-item'><div class='jingxuanVideoCard'><div id='hit'></div><span data-feed-ad-click-refer='title'>作品标题</span><span data-feed-ad-click-refer='name'>推荐昵称</span><span>· 12月12日</span></div></div>","推荐昵称"),
                ("www.instagram.com/","<article><div><span dir='auto'>sample_author</span> · 1 天</div><div id='hit'></div></article>","sample_author"),
                ("www.instagram.com/","<div><div><span dir='auto'><a href='/sample_author/'>sample_author</a></span> · 1 天</div><div id='hit'></div><footer><a href='/__sample_reader/'>__sample_reader</a>和其他用户赞了</footer></div><article><header><a href='/next/'>next</a></header></article>","sample_author"),
                ("www.instagram.com/","<article><img width=32 height=32 alt='sample_author的头像'><div id='hit'></div><footer><a href='/wrong/'>wrong</a></footer></article>","sample_author"),
                ("www.instagram.com/","<article><div id='hit'></div><footer><a href='/wrong/'>wrong</a></footer></article>",nil),
                ("www.douyin.com/","<div class='discover-video-card-item'><div id='hit'></div><span data-feed-ad-click-refer='author'>@公开卡片</span><span>2天前</span></div>","公开卡片"),
                ("www.douyin.com/?modal_id=101","<div role='dialog'><div class='swiper-slide-active'><div id='hit'></div></div><aside><a href='/user/1'>@图集作者</a></aside></div>","图集作者"),
                ("www.douyin.com/","<div data-e2e='feed-active-video'><section class='swiper-slide-active'><div id='hit'></div></section><div data-e2e='video-author'>@推荐作者</div></div><article><a href='/user/other'>其他作者</a></article>","推荐作者"),
                ("www.douyin.com/user/abc?modal_id=102","<div id='app'><div data-e2e='user-info'><h1>主页博主</h1></div><div role='dialog'><div data-e2e='video-detail'><div id='hit'></div></div><a href='/user/xyz'>作品博主</a><div data-e2e='comment-list'><a href='/user/no'>评论者</a></div></div></div>","作品博主"),
                ("www.douyin.com/note/222","<main><div class='swiper-slide-active'><div id='hit'></div></div><div data-e2e='video-info-author'>@单页博主</div></main>","单页博主"),
                ("www.douyin.com/","<div data-e2e='feed-video'><div id='hit'></div></div><div data-e2e='feed-video'><a href='/user/2'>邻帖作者</a></div>",nil),
                ("www.instagram.com/p/test/","<article><header><a href='/wrong/'>Other</a></header></article><article><header><a href='/alice.photo/'>Alice</a></header><div id='hit'></div><ul><li><a href='/wrong/'>wrong</a></li></ul></article>","alice.photo"),
                ("www.douyin.com/video/1","<div data-e2e='feed-active-video'><div data-e2e='video-author'>@小鱼🐟</div><div id='hit'></div><div class='comment-item'><a href='/user/2'>路人</a></div></div>","小鱼🐟"),
                ("www.xiaohongshu.com/explore/1","<div class='note-container'><div id='hit'></div><div class='author-wrapper'><span class='username'>春天的风</span></div><div class='comment-item'><div class='author'><span class='name'>不是作者</span></div></div></div>","春天的风"),
                ("www.xiaohongshu.com/explore/2","<article><div id='hit'></div><div class='comment-item'><span class='author'><span class='name'>评论者</span></span></div></article>",nil),
                ("www.douyin.com/note/2","<article><div id='hit'></div><blockquote><a href='/user/1'>转发引用者</a></blockquote></article>",nil)
            ]
            for (i,fixture) in fixtures.enumerated() {
                let html = "<title>case\(i)</title><style>#hit{position:fixed;inset:80px 20px;background:red}</style>"+fixture.1
                fixtureView.loadHTMLString(html,baseURL:URL(string:"https://"+fixture.0))
                for _ in 0..<60 {
                    if fixtureView.title == "case\(i)" && !fixtureView.isLoading { break }
                    try await Task.sleep(for:.milliseconds(50))
                }
                precondition(fixtureView.title == "case\(i)")
                let author = await fixtureView.author(at:NSPoint(x:300,y:200))
                print("Author test",i,author?.name ?? "-")
                precondition(author?.name == fixture.2)
                if let author {
                    let stem = author.fileStem + "-" + key + String(i)
                    precondition(author.fileStem == author.platform + "-" + author.name)
                    let result = try await x.storeImage(encoded,in:folder,stem:stem)
                    precondition(result.lastPathComponent == stem+"-1.jpg")
                    let duplicate = try await x.storeImage(encoded,in:folder,stem:stem)
                    precondition(duplicate.lastPathComponent == stem+"-2.jpg")
                }
            }
            precondition(MediaAuthor(platform:"抖音",raw:"../:/") == nil)
            let counters = MediaSequence()
            func saveTest(_ prefix:String,_ ext:String, _ sequence:MediaSequence) throws -> String {
                try sequence.write(stem:prefix,ext:ext,folder:folder) {
                    try data.write(to:$0,options:.withoutOverwriting)
                }.lastPathComponent
            }
            let samples = try [saveTest("小红书-阿青","png",counters),saveTest("小红书-阿青","mp4",counters),
                               saveTest("抖音-阿青","png",counters),saveTest("小红书-小蓝","jpg",counters)]
            precondition(samples == ["小红书-阿青-1.png","小红书-阿青-2.mp4","抖音-阿青-1.png","小红书-小蓝-1.jpg"])
            do { _ = try counters.write(stem:"小红书-阿青",ext:"jpg",folder:folder) { _ in throw CocoaError(.fileWriteNoPermission) }; fatalError() }
            catch CocoaError.fileWriteNoPermission {}
            let resumed = try saveTest("小红书-阿青","jpg",MediaSequence())
            precondition(resumed == "小红书-阿青-3.jpg")
            print("Sequence passed",samples,resumed)
            let other = folder.appendingPathComponent("other",isDirectory:true)
            try FileManager.default.createDirectory(at:other,withIntermediateDirectories:true)
            let series = "小红书-示例作者"
            let isolated = try await x.storeImage(encoded,in:other,stem:series)
            let oneFile = try await x.storeImage(encoded,in:folder,stem:series)
            let twoFile = try await x.storeImage(encoded,in:folder,stem:series)
            let threeFile = try await x.storeImage(encoded,in:folder,stem:series)
            precondition(isolated.lastPathComponent == series+"-1.jpg" && oneFile.lastPathComponent == isolated.lastPathComponent)
            try FileManager.default.removeItem(at:twoFile)
            try FileManager.default.removeItem(at:threeFile)
            let reused = try await x.storeImage(encoded,in:folder,stem:series)
            precondition(reused.lastPathComponent == series+"-2.jpg")
            try FileManager.default.removeItem(at:reused)
            try data.write(to:folder.appendingPathComponent(series+"-4.jpg"))
            try data.write(to:folder.appendingPathComponent(series+"-5.jpg"))
            try data.write(to:folder.appendingPathComponent(series+"-99.txt"))
            let following = try await x.storeImage(encoded,in:folder,stem:series)
            precondition(following.lastPathComponent == series+"-6.jpg")
            try FileManager.default.removeItem(at:isolated)
            let reset = try await x.storeImage(encoded,in:other,stem:series)
            precondition(reset.lastPathComponent == series+"-1.jpg")
            print("After deletion:",reused.lastPathComponent,following.lastPathComponent,reset.lastPathComponent)
            MediaFolder.set(folder,for:a.id)
            MediaFolder.set(other,for:b.id)
            defer { MediaFolder.set(nil,for:a.id); MediaFolder.set(nil,for:b.id) }
            precondition(x.mediaFolder.path == folder.path && y.mediaFolder.path == other.path)
            let picture = try await y.storeImage(source,in:y.mediaFolder)
            precondition(picture.deletingLastPathComponent().path == other.path)
            let pos = NSPoint(x:300,y:200)
            _ = try await x.evaluateJavaScript("""
                const photo = document.querySelector('img');
                photo.style.pointerEvents='none';
                const cover = document.createElement('canvas');
                cover.width=1280;cover.height=720;
                cover.style.cssText='position:fixed;inset:0;width:100vw;height:100vh';
                document.body.append(cover);
                const ctx=cover.getContext('2d');
                ctx.fillStyle='black';ctx.fillRect(0,0,1280,720);
                true
            """)
            let old = try await x.imageSource(at:pos)
            let black = try await x.storeImage(old,in:folder)
            do { try GalleryCheck.validate(black); preconditionFailure("expected blank") }
            catch GalleryError.blank {}
            let sharedStem = "抖音-测试" + key
            let correct = try await x.saveGallery(at:pos,folder:folder,capture:false,stem:sharedStem)
            precondition(correct.lastPathComponent == sharedStem+"-1.jpg")
            precondition(FileManager.default.contentsEqual(atPath:first.path,andPath:correct.path))
            _ = try await x.evaluateJavaScript("""
                photo.style.display='none';
                const shadow = new Image();
                shadow.style.cssText=cover.style.cssText;
                shadow.src=cover.toDataURL();document.body.append(shadow);
                ctx.clearRect(0,0,1280,720);true
            """)
            try await Task.sleep(for:.milliseconds(250))
            let before = try FileManager.default.contentsOfDirectory(atPath:folder.path)
            do { _ = try await x.saveGallery(at:pos,folder:folder,capture:false); preconditionFailure("saved blank") }
            catch GalleryError.unavailable {}
            let after = try FileManager.default.contentsOfDirectory(atPath:folder.path)
            precondition(before.count==after.count)
            _ = try await x.evaluateJavaScript("photo.style.display='block';true")
            let retry = try await x.saveGallery(at:pos,folder:folder,capture:false)
            precondition(FileManager.default.contentsEqual(atPath:first.path,andPath:retry.path))
            print("Gallery: old black canvas reproduced, photo recovered, black and transparent skipped")
            if let fixture = ProcessInfo.processInfo.environment["TEST_VIDEO"] {
                _ = try await x.evaluateJavaScript("document.body.innerHTML='<video preload=none style=width:100vw;height:100vh src=/movie.mp4></video>';true")
                let direct = try await x.videoSource(at:NSPoint(x:300,y:200))
                let movie = try await x.downloadFile(direct,in:x.mediaFolder,video:true,stem:sharedStem)
                let duplicate = try await x.downloadFile(direct,in:x.mediaFolder,video:true,stem:sharedStem)
                precondition(movie.lastPathComponent == sharedStem+"-2.mp4")
                precondition(movie != duplicate && movie.deletingLastPathComponent().path == folder.path)
                precondition(FileManager.default.contentsEqual(atPath:movie.path,andPath:fixture))
                print("MP4 save passed",movie.lastPathComponent,duplicate.lastPathComponent)
            }
            if let id = ProcessInfo.processInfo.environment["TEST_X_POST"] {
                let firstURL = try await PublicXVideo.resolve(id:id,index:0,poster:"")
                let secondURL = try await PublicXVideo.resolve(id:id,index:1,poster:"")
                precondition(firstURL != secondURL && firstURL.pathExtension == "mp4" && secondURL.pathExtension == "mp4")
                print("Public X MP4 selection passed",firstURL.host ?? "-")
            }
            MediaFolder.set(nil,for:a.id)
            precondition(x.mediaFolder == MediaFolder.url() && y.mediaFolder.path == other.path)
            print("Per-site folders passed")
            let windowCount = NSApp.windows.filter { $0.isVisible }.count
            func waitForPage(_ title:String) async throws {
                for _ in 0..<80 {
                    if !x.isLoading && x.title == title { return }
                    try await Task.sleep(for:.milliseconds(50))
                }
                fatalError("Expected \(title), got \(String(describing:x.title))")
            }
            let cases = [
                "const a=document.createElement('a');a.href='/user/profile/avatar.html?src=link';a.target='_blank';document.body.append(a);a.click()",
                "window.open('/user/profile/avatar.html?src=script','_blank')",
                "const w=window.open('about:blank','_blank');setTimeout(()=>w.location.href='/user/profile/avatar.html?src=delayed',100)"
            ]
            for script in cases {
                _ = try await x.evaluateJavaScript("(()=>{"+script+"; return true;})()")
                try await waitForPage("Profile")
                precondition(x.canGoBack && NSApp.windows.filter { $0.isVisible }.count == windowCount)
                print("In-place profile",x.url?.query ?? "")
                x.goBack()
                try await waitForPage("(7) Local")
                let session = try await x.evaluateJavaScript(js) as? String
                precondition(session == one)
            }
            let again = Store(d)
            precondition(again.current?.id == a.id && again.items.first?.id == b.id && again.current?.zoom == 1.1)
            try await Task.sleep(for:.seconds(1))
            let restored = try await again.pages[a.id]!.view.evaluateJavaScript(js) as? String
            precondition(restored == one)
            store.suspend(a)
            store.suspend(b)
            again.suspend(a)
        }
        try await Task.sleep(for:.milliseconds(500))
        for id in [a.id,b.id] { try await Store.erase(id) }
        print("PASS")
    }
}
