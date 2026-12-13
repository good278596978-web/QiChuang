import SwiftUI

let jade = Color(red:0.04,green:0.55,blue:0.48)
struct Badge: View {
    let s: Service
    var size: CGFloat = 36
    var body: some View {
        let c = Color(hue:s.hue,saturation:0.77,brightness:0.86)
        Image(systemName:s.symbol).font(.system(size:size*0.5,weight:.medium))
            .foregroundStyle(.white).frame(width:size,height:size)
            .background(LinearGradient(colors:[c,c.opacity(0.8)],startPoint:.topLeading,endPoint:.bottomTrailing), in:RoundedRectangle(cornerRadius:size*0.29))
    }
}
struct Editor: View {
    @EnvironmentObject var store: Store
    @State var s: Service
    var body: some View {
        let editing = store.items.contains { $0.id == s.id }
        let url = Service.parse(s.address)
        VStack(alignment:.leading,spacing:16) {
            HStack {
                if let saved = store.items.first(where:{ $0.id == s.id && $0.address == s.address }) {
                    SiteIcon(s:saved,browser:store.pages[s.id])
                } else { Badge(s:s) }
                Text(editing ? "编辑网站" : "添加网站").font(.title2.bold()) }
            TextField("显示名称（可选）",text:$s.name)
            TextField("网址，例如 example.com",text:$s.address)
            if url == nil && !s.address.isEmpty { Text("请输入有效的 HTTP 或 HTTPS 网址").foregroundStyle(.red) }
            Text("自动获取网站图标，以下颜色用于备用图标。").font(.callout).foregroundStyle(.secondary)
            HStack(spacing:12) {
                ForEach([0.01,0.055,0.12,0.38,0.45,0.55,0.64,0.75,0.93],id:\.self) { h in
                    Button { s.hue = h } label: {
                        Circle().fill(Color(hue:h,saturation:0.77,brightness:0.86)).frame(width:23,height:23)
                            .overlay { if s.hue == h { Image(systemName:"checkmark").foregroundStyle(.white) } }
                    }.buttonStyle(.plain)
                }
            }
            Text(editing ? "修改地址会保留原有网站数据。" : "每次添加都有独立的登录状态，可重复添加同一网站。").font(.callout).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("取消") { store.editor = nil }.keyboardShortcut(.cancelAction)
                Button(editing ? "保存" : "添加") {
                    guard let url else { return }
                    s.name = s.name.trimmingCharacters(in:.whitespacesAndNewlines)
                    if s.name.isEmpty { s.name = url.host ?? "网站" }
                    s.address = url.absoluteString
                    store.save(s)
                }.keyboardShortcut(.defaultAction).disabled(url == nil)
            }
        }.textFieldStyle(.roundedBorder).controlSize(.large).padding(26).frame(width:440)
    }
}
