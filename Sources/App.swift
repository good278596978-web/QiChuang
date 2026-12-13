import SwiftUI
import WebKit

struct NavigationControls: View {
    @ObservedObject var b: Browser
    let s: Service
    var body: some View {
        HStack(spacing:2) {
            Button { b.view.goBack() } label: { Image(systemName:"chevron.left").frame(width:28,height:28).contentShape(Rectangle()) }.help("后退")
            Button { b.view.goForward() } label: { Image(systemName:"chevron.right").frame(width:28,height:28).contentShape(Rectangle()) }.help("前进")
            Button { if b.loading { b.view.stopLoading() } else if b.error != nil || b.view.url == nil { b.go(s.url) } else { b.view.reload() } } label: { Image(systemName:b.loading ? "xmark" : "arrow.clockwise").frame(width:28,height:28).contentShape(Rectangle()) }.help("刷新或停止")
            Button { b.go(s.url) } label: { Image(systemName:"house").frame(width:28,height:28).contentShape(Rectangle()) }.help("返回网站首页")
        }.buttonStyle(.plain)
    }
}

struct SiteHeading: View {
    @ObservedObject var b: Browser
    let s: Service
    var body: some View {
        VStack(spacing:0) {
            Text(s.name).font(.headline).help(s.name)
            HStack(spacing:4) {
                if b.loading { ProgressView().controlSize(.mini) }
                Text(b.host.isEmpty ? (s.url.host ?? "") : b.host)
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    .help(b.view.url?.absoluteString ?? s.address)
            }
        }.lineLimit(1).truncationMode(.middle).frame(maxWidth:196)
    }
}

struct SiteActions: View {
    let b: Browser
    let s: Service
    @EnvironmentObject var store: Store
    var body: some View {
        HStack(spacing:6) {
            Button { if let url = b.view.url, ["https","http"].contains(url.scheme) { NSWorkspace.shared.open(url) } } label: { Image(systemName:"safari").frame(width:28,height:28).contentShape(Rectangle()) }.help("在默认浏览器中打开")
            Menu {
                Button("编辑网站") { store.editor = s }
                FolderMenu(site:s)
                Button("添加另一个账号") { store.add(s) }
                Button("复制当前网址") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(b.view.url?.absoluteString ?? s.address,forType:.string)
                }
                Divider()
                Button("放大") { store.zoom(0.1) }
                Button("缩小") { store.zoom(-0.1) }
                Button("还原缩放（当前 \(Int((s.zoom*100).rounded()))%）") { store.zoom(0) }
                Divider()
                Button("休眠网站") { store.suspend(s) }
            } label: { Image(systemName:"ellipsis.circle") }.menuStyle(.borderlessButton).fixedSize().help("更多操作")
        }.buttonStyle(.plain)
    }
}
struct Page: View {
    let b: Browser
    @State private var failure: String?
    let s: Service
    @EnvironmentObject var store: Store
    var body: some View {
        VStack(spacing:0) {
            if let error = failure {
                ContentUnavailableView {
                    Label("暂时无法打开网页",systemImage:"wifi.exclamationmark")
                } description: { Text(error) } actions: {
                    Button("重新打开首页") { b.go(s.url) }
                    Button("编辑网址") { store.editor = s }
                }
            } else { WebPage(browser:b) }
        }
        .onReceive(b.$error.removeDuplicates()) { failure = $0 }
    }
}
struct Root: View {
    @EnvironmentObject var store: Store
    private var siteTitle: some ToolbarContent {
        ToolbarItem(placement:.principal) {
            if let s = store.current, let b = store.pages[s.id] {
                SiteHeading(b:b,s:s)
            } else {
                Text("栖窗").font(.headline)
            }
        }
    }
    var body: some View {
        HStack(spacing:0) {
            if store.sidebar { Rail() }
            if let s = store.current, let b = store.pages[s.id] {
                Page(b:b,s:s).id(s.id)
            } else {
                ContentUnavailableView {
                    Label(store.items.isEmpty ? "添加第一个网站" : "选择网站", systemImage:"macwindow")
                } actions: {
                    if !store.items.isEmpty {
                        Button("打开「\(store.items[0].name)」") { store.select(store.items.first) }
                    }
                    Button("添加网站") { store.add() }.buttonStyle(.borderedProminent)
                }
            }
        }.frame(minWidth:800,minHeight:540)
            .navigationTitle(store.current?.name ?? "栖窗")
            .toolbarBackground(Color(nsColor: .windowBackgroundColor), for: .windowToolbar)
            .toolbarBackground(.visible, for: .windowToolbar)
            .toolbar {
                ToolbarItem(placement:.navigation) { Button { store.sidebar.toggle() } label: { Image(systemName:"sidebar.left") }.help("显示或隐藏侧边栏") }
                if let s = store.current, let b = store.pages[s.id] {
                    ToolbarItem(placement:.navigation) { NavigationControls(b:b,s:s) }
                    ToolbarItem(placement:.primaryAction) { SiteActions(b:b,s:s).environmentObject(store) }
                }
                if #available(macOS 26.0, *) {
                    siteTitle.sharedBackgroundVisibility(.hidden)
                } else {
                    siteTitle
                }
            }
            .sheet(item:$store.editor) { Editor(s:$0).environmentObject(store) }
            .alert("移除「\(store.removing?.name ?? "")」？",isPresented:Binding(get:{store.removing != nil},set:{ if !$0 { store.removing = nil } }),presenting:store.removing) { s in
                Button("移除",role:.destructive) { store.remove(s) }
                Button("取消",role:.cancel) {}
            } message: { _ in Text("将删除此条目的本地登录状态和网页数据。其他账号不受影响。") }
    }
}
@main struct Habitat: App {
    @NSApplicationDelegateAdaptor(AppLifecycle.self) private var lifecycle
    @StateObject private var store = Store()
    var body: some Scene {
        Window("栖窗",id:"main") { Root().environmentObject(store).tint(jade).background(BackgroundOnClose()).onAppear { MessageAlerts.shared.start(store) } }
            .defaultSize(width:1120,height:760)
            .windowToolbarStyle(.unified(showsTitle:false))
            .commands {
                CommandGroup(replacing:.newItem) {
                    Button("添加网站") { store.add() }.keyboardShortcut("n")
                    Divider()
                    Button("保存鼠标下的图片") {
                        if let page = NSApp.keyWindow?.contentView as? ImageWebView { page.saveHoveredImage() }
                        else if let site = store.current { store.pages[site.id]?.view.saveHoveredImage() }
                    }.keyboardShortcut("s",modifiers:[.command,.shift])
                    Button("保存鼠标下的视频") {
                        if let page = NSApp.keyWindow?.contentView as? ImageWebView { page.saveHoveredVideo() }
                        else if let site = store.current { store.pages[site.id]?.view.saveHoveredVideo() }
                    }.keyboardShortcut("v",modifiers:[.command,.shift])
                    if let site = store.current { FolderMenu(site:site) }
                    Button("更改默认保存文件夹…") { MediaFolder.choose() }
                    Button("打开默认保存文件夹") { MediaFolder.reveal() }
                }
                CommandMenu("网站") {
                    Button("测试私信通知") { MessageAlerts.shared.test() }
                    Divider()
                    Button("切换侧边栏") { store.sidebar.toggle() }.keyboardShortcut("s",modifiers:[.command,.control])
                    ForEach(0..<9,id:\.self) { i in
                        Button(store.items.indices.contains(i) ? store.items[i].name : "网站 \(i+1)") {
                            if store.items.indices.contains(i) { store.select(store.items[i]) }
                        }.keyboardShortcut(KeyEquivalent(Character(String(i+1)))).disabled(!store.items.indices.contains(i))
                    }
                    Divider()
                    Button("刷新") { if let s = store.current, let b = store.pages[s.id] { if b.error != nil { b.go(s.url) } else { b.view.reload() } } }.keyboardShortcut("r")
                    Button("放大") { store.zoom(0.1) }.keyboardShortcut("=")
                    Button("缩小") { store.zoom(-0.1) }.keyboardShortcut("-")
                    Button("还原缩放") { store.zoom(0) }.keyboardShortcut("0")
                }
            }
    }
}
