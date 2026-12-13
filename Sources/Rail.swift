import SwiftUI

private struct ResizeHandle: NSViewRepresentable {
    @Binding var width: Double

    final class Grip: NSView {
        var resize: (Double) -> Void = { _ in }
        private var offset = 0.0
        override func resetCursorRects() {
            super.resetCursorRects()
            addCursorRect(bounds, cursor: .resizeLeftRight)
        }
        override func mouseDown(with event: NSEvent) {
            offset = event.locationInWindow.x - convert(NSPoint(x:bounds.maxX,y:0),to:nil).x
            if event.clickCount == 2 { resize(208) }
        }
        override func mouseDragged(with event: NSEvent) {
            guard let window else { return }
            let origin = window.contentView?.convert(NSPoint.zero,to:nil).x ?? 0
            resize(event.locationInWindow.x - origin - offset)
        }
    }
    func makeNSView(context: Context) -> Grip {
        let grip = Grip()
        grip.toolTip = "拖动调整侧栏宽度，双击恢复默认宽度"
        return grip
    }
    func updateNSView(_ grip: Grip, context: Context) {
        grip.resize = { width = Rail.clamp($0) }
    }
}

private struct Unread: View {
    @ObservedObject var browser: Browser
    var body: some View {
        if browser.messages > 0 {
            Circle().fill(.red).frame(width:10,height:10)
                .overlay(Circle().stroke(Color(nsColor:.windowBackgroundColor),lineWidth:1.5))
                .offset(x:3,y:-3).accessibilityLabel("有未读私信")
        } else if !browser.count.isEmpty {
            Text(browser.count).font(.system(size:9,weight:.bold))
                .foregroundStyle(.white).padding(.horizontal,4).frame(minWidth:14,minHeight:14)
                .background(.red,in:Capsule()).fixedSize().offset(x:5,y:-5)
        }
    }
}

struct Rail: View {
    @EnvironmentObject var store: Store
    @State private var hoveringEdge = false
    @AppStorage("sidebarWidth") private var savedWidth = 208.0
    static func clamp(_ value: Double) -> Double { min(360,max(60,value.rounded())) }
    private var width: Double { Self.clamp(savedWidth) }
    private var compact: Bool { width < 116 }
    private var fontSize: Double { min(14,max(11,13 + (width - 208)/44)) }

    private func row(_ s: Service) -> some View {
        let icon = SiteIcon(s:s,browser:store.pages[s.id])
            .overlay(alignment:.topTrailing) {
                if let page = store.pages[s.id] { Unread(browser:page) }
            }
        return ViewThatFits(in:.horizontal) {
            if !compact {
                HStack(spacing:8) {
                    icon
                    Text(s.name).font(.system(size:fontSize)).fixedSize()
                    Spacer(minLength:0)
                }
                HStack(spacing:8) {
                    icon
                    Text(s.name).font(.system(size:11)).fixedSize()
                    Spacer(minLength:0)
                }
            }
            icon.frame(maxWidth:.infinity)
        }
        .lineLimit(1).frame(maxWidth:.infinity).padding(.horizontal,8).frame(height:45)
        .background(store.selection == s.id ? jade.opacity(0.15) : Color.clear,in:RoundedRectangle(cornerRadius:compact ? 13 : 10,style:.continuous))
        .contentShape(Rectangle())
    }

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            if !compact {
                Text("我的网站").font(.system(size:min(11,fontSize-1),weight:.semibold))
                    .foregroundStyle(.secondary).padding(.leading,9).padding(.top,6)
            }
            ScrollView {
                VStack(spacing:3) {
                    ForEach(store.items) { s in
                        Button { store.select(s) } label: { row(s) }
                        .accessibilityLabel(s.name).help(s.name + "\n" + s.address).contextMenu {
                            Button("编辑网站") { store.editor = s }
                            FolderMenu(site:s)
                            Button("添加另一个账号") { store.add(s) }
                            Divider()
                            Button("上移") { store.move(s,-1) }.disabled(s.id == store.items.first?.id)
                            Button("下移") { store.move(s,1) }.disabled(s.id == store.items.last?.id)
                            Button("休眠网站") { store.suspend(s) }.disabled(store.pages[s.id] == nil)
                            Divider()
                            Button("移除网站…",role:.destructive) { store.removing = s }
                        }
                    }
                }.frame(maxWidth:.infinity)
            }
            Divider()
            Button { store.add() } label: {
                HStack(spacing:7) {
                    Image(systemName:"plus.circle.fill").font(.system(size:compact ? 22 : 16))
                    if !compact { Text("添加网站").font(.system(size:fontSize,weight:.semibold)).lineLimit(1) }
                }.padding(.horizontal,8).frame(maxWidth:.infinity,alignment:compact ? .center : .leading)
                    .frame(height:36).contentShape(Rectangle())
            }.accessibilityLabel("添加网站").help("添加网站")
        }
        .buttonStyle(.plain).padding(.vertical,12).padding(.horizontal,width >= 190 ? 12 : 8)
        .frame(width:width)
        .background {
            RoundedRectangle(cornerRadius:compact ? 18 : 16,style:.continuous)
                .fill(.primary.opacity(0.055))
                .padding(.horizontal,4)
                .padding(.vertical,6)
        }
        .overlay(alignment:.trailing) {
            ResizeHandle(width:$savedWidth)
                .frame(width:8)
                .overlay {
                    Capsule().fill(.secondary.opacity(hoveringEdge ? 0.45 : 0))
                        .frame(width:3,height:36).allowsHitTesting(false)
                }
                .onHover { hoveringEdge = $0 }
        }
    }
}
