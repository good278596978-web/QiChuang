import AppKit
import WebKit
import UserNotifications

// Runs in WebKit's isolated content world. Only an unread count crosses the bridge.
@MainActor final class MessageProbe: NSObject, WKScriptMessageHandler {
    weak var browser: Browser?
    static let name = "inboxBadge"
    func install(_ controller: WKUserContentController) {
        controller.add(self, contentWorld:.defaultClient, name:Self.name)
        controller.addUserScript(WKUserScript(source:Self.script, injectionTime:.atDocumentEnd,
            forMainFrameOnly:true, in:.defaultClient))
    }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let b = browser, message.webView === b.view, message.frameInfo.isMainFrame,
              let page = message.frameInfo.request.url, let number = message.body as? Int,
              page.scheme == b.home.scheme, page.port == b.home.port,
              let host = page.host, let home = b.home.host,
              host == home || host == "www." + home || home == "www." + host else { return }
        b.setMessages(min(max(number,0),9999))
    }
    static let script = #"""
    (() => {
      const inbox = /^(?:私信|私訊|私聊|消息|訊息|聊天|messages?|direct messages?|chats?|inbox)$/i;
      const path = /^\/(?:messages?|messaging|direct|inbox|im|chats?)(?:\/|$)/i;
      const unread = /未[读讀]|新私[信訊]|新消息|unread|new messages?/i;
      const digits = /(?:^|[^0-9])([0-9]{1,4})\+?(?![0-9])/;
      const count = text => Number((text.match(digits)||[])[1] || 0);
      const label = e => e.getAttribute('aria-label') || e.getAttribute('title') || '';
      let last = -1, roots = [], pending = 0;
      function scan() {
        pending = 0;
        let value = 0;
        for (const el of roots) {
          if (!el.isConnected || el.hidden || el.getAttribute('aria-hidden') === 'true') continue;
          const desc = label(el);
          const direct = el.getAttribute('data-unread-count') ?? el.getAttribute('data-unread');
          if (direct != null) value = Math.max(value,direct === 'true' ? 1 : count(direct));
          if (/^(?:messages?|direct messages?|私信|私訊|訊息|消息)[ ,，:：·(（]+\d+/i.test(desc))
            value = Math.max(value,count(desc));
          const text = (el.textContent || '').trim().slice(0,80);
          if (unread.test(desc)) value = Math.max(value,count(desc)||1);
          if (/^(?:私信|私訊|消息|訊息|聊天|messages?|chats?|inbox)?\s*[(（]?\d{1,4}\+?[)）]?$/i.test(text))
            value = Math.max(value,count(text));
          for (const badge of el.querySelectorAll('[data-unread],[data-unread-count],[aria-label],[class*="badge" i],[class*="unread" i],[class*="red-dot" i],[class*="reddot" i],span,div')) {
            const n = badge.getAttribute('data-unread-count') ?? badge.getAttribute('data-unread');
            const a = label(badge);
            const t = badge.childElementCount ? '' : (badge.textContent || '').trim();
            let dot = /(?:badge[-_]?dot|red[-_]?dot|unread[-_]?dot)/i.test(badge.getAttribute('class')||'');
            // Some inboxes draw a plain, unlabelled red circle.
            if (!dot && !badge.childElementCount && !t && !a && badge.matches('span,div')) {
              const style = getComputedStyle(badge);
              const w = parseFloat(style.width), h = parseFloat(style.height);
              const rgb = style.backgroundColor.match(/^rgba?\((\d+),\s*(\d+),\s*(\d+)/);
              dot = w >= 4 && w <= 16 && Math.abs(w-h) <= 2 && parseFloat(style.borderRadius) >= w/2 &&
                    rgb && +rgb[1] > 155 && +rgb[1] > +rgb[2]+65 && +rgb[1] > +rgb[3]+40;
            }
            if (n == null && !unread.test(a) && !dot && !/^\d{1,4}\+?$/.test(t)) continue;
            if (badge.hidden || !badge.getClientRects().length) continue;
            const css = getComputedStyle(badge);
            if (css.visibility !== 'visible' || css.opacity === '0') continue;
            if (n != null) value = Math.max(value,n === 'true' ? 1 : count(n));
            else value = Math.max(value,count(a)||count(t)||1);
          }
        }
        const title = document.title;
        if (/^\s*[(\[]\d+\+?[)\]]\s*(?:私信|私訊|direct messages?|messages\b)|\d+\s*(?:条|條)?(?:新|未读|未讀)?私[信訊]|\d+ (?:new|unread) (?:direct )?messages?/i.test(title))
          value = Math.max(value,count(title));
        if (value !== last) { last = value; window.webkit.messageHandlers.inboxBadge.postMessage(value); }
      }
      function schedule() { if (!pending) pending = setTimeout(scan,300); }
      const observer = new MutationObserver(schedule);
      function discover() {
        observer.disconnect();
        const set = new Set();
        for (const el of document.querySelectorAll('a[href*="messag"],a[href*="/direct"],a[href*="/inbox"],a[href*="/im"],a[href*="/chat"],nav a,nav button,[class*="private-message"],[class*="message-entry"],[role=navigation] [role=link], [aria-label], [title]')) {
          if (el.closest('article,[role=article],main [role=feed]')) continue;
          const target = el.closest('a,button,[role=link],[role=button],[role=tab]') || el;
          const route = target.tagName === 'A' && target.origin === location.origin && path.test(target.pathname);
          const desc = label(el).trim();
          if (route || inbox.test(desc) || el.matches('[class*="private-message"],[class*="message-entry"]') || /^(?:messages?|direct messages?|私信|私訊|訊息|消息)[ ,，:：·(（]+\d+/i.test(desc)
              || (target.closest('nav,[role=navigation]') && inbox.test((el.textContent||'').replace(/[\s0-9+()（）]/g,'')))) {
            if (target.childElementCount < 20 && !target.matches('main,article,section,[role=feed]')) set.add(target);
          }
        }
        roots = [...set].slice(0,12);
        for (const root of [...roots,document.querySelector('title')]) {
          if (root) observer.observe(root,{subtree:true,childList:true,characterData:true,attributes:true,
              attributeFilter:['aria-label','data-unread','data-unread-count','class','hidden','style']});
        }
        scan();
      }
      discover();
      setTimeout(discover,1500);
      setInterval(discover,8000);
      window.addEventListener('pageshow',discover);
    })();
    """#
}

final class MessageAlerts: NSObject, UNUserNotificationCenterDelegate {
    static let shared = MessageAlerts()
    @MainActor weak var store: Store?
    @MainActor func start(_ store: Store) {
        guard self.store == nil else { return }
        self.store = store
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options:[.alert,.badge,.sound]) { _,_ in }
        store.updateDock()
    }
    @MainActor func post(_ s: Service) {
        guard store != nil else { return }
        let content = UNMutableNotificationContent()
        content.title = s.name
        content.body = "收到新私信"
        content.sound = .default
        content.userInfo = ["site":s.id.uuidString]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier:s.id.uuidString,content:content,trigger:nil)) { error in
            if let error { NSLog("Notification: %@",error.localizedDescription) }
        }
    }
    @MainActor func clear(_ id: UUID) {
        guard store != nil else { return }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers:[id.uuidString])
        center.removeDeliveredNotifications(withIdentifiers:[id.uuidString])
    }
    @MainActor func test() {
        Task {
            let center = UNUserNotificationCenter.current()
            do {
                guard try await center.requestAuthorization(options:[.alert,.badge,.sound]) else {
                    let alert = NSAlert()
                    alert.messageText = "未开启通知"
                    alert.informativeText = "请在「系统设置 → 通知 → 栖窗」中允许通知，并选择横幅或提醒。"
                    alert.runModal()
                    return
                }
                let content = UNMutableNotificationContent()
                content.title = "栖窗"
                content.body = "私信提醒测试成功"
                try await center.add(UNNotificationRequest(identifier:"test",content:content,trigger:nil))
            } catch { NSAlert(error:error).runModal() }
        }
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner,.list,.sound])
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        let id = response.notification.request.content.userInfo["site"] as? String
        DispatchQueue.main.async {
            if let store = self.store, let s = store.items.first(where: { $0.id.uuidString == id }) { store.select(s) }
            NSApp.unhide(nil)
            NSApp.activate(ignoringOtherApps:true)
            if let window = NSApp.windows.first(where: { $0.toolbar != nil }) {
                if window.isMiniaturized { window.deminiaturize(nil) }
                window.makeKeyAndOrderFront(nil)
            }
            completionHandler()
        }
    }
}
