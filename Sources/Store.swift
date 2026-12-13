import SwiftUI
import WebKit

@MainActor final class Store: ObservableObject {
    @Published var items: [Service] = []
    @Published var selection: UUID?
    @Published var editor: Service?
    @Published var removing: Service?
    @Published var sidebar = true
    var alertHandler: (Service) -> Void = { MessageAlerts.shared.post($0) }
    func updateDock() {
        let any = pages.values.contains { $0.messages > 0 }
        NSApp.dockTile.badgeLabel = any ? "●" : nil
    }
    var pages = [UUID:Browser]()
    let defaults: UserDefaults
    var current: Service? { items.first { $0.id == selection } }
    init(_ defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey:"services"), let saved = try? JSONDecoder().decode([Service].self,from:data) {
            items = saved.filter { Service.parse($0.address)?.absoluteString == $0.address }
        }
        select(items.first { $0.id.uuidString == defaults.string(forKey:"last") })
    }
    func persist() { defaults.set(try? JSONEncoder().encode(items), forKey:"services") }
    func select(_ s: Service?) {
        if let s, pages[s.id] == nil {
            let page = Browser(s,start:false)
            pages[s.id] = page
            page.onMessages = { [weak self] count, increased in
                guard let self, let site = self.items.first(where: { $0.id == s.id }) else { return }
                self.updateDock()
                if count == 0 { MessageAlerts.shared.clear(site.id) }
                if increased { self.alertHandler(site) }
            }
            page.go(s.url)
        }
        selection = s?.id
        defaults.set(selection?.uuidString,forKey:"last")
    }
    func add(_ template: Service? = nil) {
        var s = template ?? Service(name:"",address:"")
        s.id = UUID()
        if let template {
            var i = 2
            while items.contains(where: { $0.name == s.name }) { s.name = template.name + " \(i)"; i += 1 }
        }
        editor = s
    }
    func save(_ s: Service) {
        if let i = items.firstIndex(where: { $0.id == s.id }) {
            if items[i].address != s.address {
                pages[s.id]?.resetMessages()
                pages[s.id]?.home = s.url
                pages[s.id]?.icons = []
                pages[s.id]?.go(s.url)
            }
            items[i] = s
        } else { items.append(s) }
        editor = nil
        persist()
        select(s)
    }
    func move(_ s: Service, _ step: Int) {
        guard let i = items.firstIndex(of:s), items.indices.contains(i+step) else { return }
        items.swapAt(i,i+step)
        persist()
    }
    func suspend(_ s: Service) {
        if selection == s.id { select(nil) }
        pages.removeValue(forKey:s.id)?.close()
        MessageAlerts.shared.clear(s.id)
        updateDock()
        objectWillChange.send()
    }
    func remove(_ s: Service) {
        suspend(s)
        IconLoader.clear(s.id)
        MediaFolder.set(nil,for:s.id)
        items.removeAll { $0.id == s.id }
        persist()
        Task {
            do { try await Self.erase(s.id) }
            catch { NSAlert(error:error).runModal() }
        }
    }
    static func erase(_ id: UUID) async throws {
        await WKWebsiteDataStore(forIdentifier:id).removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        for _ in 0..<6 {
            try await Task.sleep(for:.seconds(1))
            do { try await WKWebsiteDataStore.remove(forIdentifier:id); return }
            catch { continue }
        }
        try await WKWebsiteDataStore.remove(forIdentifier:id)
    }
    func zoom(_ delta: Double) {
        guard let i = items.firstIndex(where: { $0.id == selection }) else { return }
        items[i].zoom = delta == 0 ? 1 : min(3,max(0.5,items[i].zoom + delta))
        pages[items[i].id]?.view.pageZoom = items[i].zoom
        persist()
    }
}

