import WebKit

// Serialize the final write only. A failed transfer must not consume a number.
final class MediaSequence: @unchecked Sendable {
    static let shared = MediaSequence()
    private let lock = NSLock()
    private static let mediaExtensions: Set<String> = ["jpg","jpeg","png","webp","gif","heic","heif","avif","tif","tiff","bmp","mp4","mov","webm","m4v"]

    func write(stem:String, ext:String, folder:URL, writer:(URL)throws->Void) throws -> URL {
        guard !stem.isEmpty, !stem.contains("/"), !stem.hasPrefix(".") else { throw CocoaError(.fileWriteInvalidFileName) }
        lock.lock()
        defer { lock.unlock() }
        let prefix = stem.precomposedStringWithCanonicalMapping + "-"
        // Finder can delete, rename or move files while the app is running.
        // Recompute the high-water mark from the destination on every save.
        var last = 0
        let names = try FileManager.default.contentsOfDirectory(atPath:folder.path)
        for name in names where name.hasPrefix(prefix) {
            let file = name as NSString
            guard Self.mediaExtensions.contains(file.pathExtension.lowercased()) else { continue }
            let digits = file.deletingPathExtension.dropFirst(prefix.count)
            guard digits.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let number = Int(digits), number > last,
                  (try? folder.appendingPathComponent(name).resourceValues(forKeys:[.isRegularFileKey]).isRegularFile) == true
            else { continue }
            last = number
        }
        while last < Int.max {
            last += 1
            let dest = folder.appendingPathComponent(prefix + String(last) + "." + ext)
            do {
                try writer(dest)
                return dest
            } catch CocoaError.fileWriteFileExists { continue }
        }
        throw CocoaError(.fileWriteFileExists)
    }
}


struct MediaAuthor {
    let platform:String
    let name:String

    init?(platform:String, raw:String) {
        // Keep dots in Instagram handles, Unicode names and emoji, but never path separators.
        let banned = CharacterSet(charactersIn:"/\\:*?\"<>|\u{202a}\u{202b}\u{202c}\u{202d}\u{202e}\u{2066}\u{2067}\u{2068}\u{2069}")
            .union(.controlCharacters)
        let clean = raw.components(separatedBy:banned).joined(separator:" ")
            .split(whereSeparator: { $0.isWhitespace }).joined(separator:" ")
            .trimmingCharacters(in:CharacterSet(charactersIn:" .@"))
        var result = ""
        for c in clean {
            guard result.utf8.count + String(c).utf8.count <= 144 else { break }
            result.append(c)
        }
        guard !result.isEmpty else { return nil }
        self.name = result
        self.platform = platform
    }

    var fileStem:String { platform + "-" + name }

    static func platform(_ url:URL?) -> String? {
        guard let host = url?.host?.lowercased() else { return nil }
        for (domain,label) in [("instagram.com","Instagram"),("douyin.com","抖音"),("xiaohongshu.com","小红书"),("xhslink.com","小红书"),("xhslink.cn","小红书")] {
            if host == domain || host.hasSuffix("." + domain) { return label }
        }
        return nil
    }

    // Called only on a save. Anchor the search to the selected post, never the whole feed.
    static let script = #"""
    const hit = document.elementFromPoint(fx*innerWidth,fy*innerHeight);
    if (!hit) return '';
    const comments = '[data-e2e*="comment" i],.comment-item,.comments-container,.comment-list,[data-testid*="comment" i],blockquote';
    if (hit.closest(comments)) return '';
    const visible = el => {
      if (!el || !el.getClientRects().length || el.closest('[hidden],[inert],[aria-hidden="true"]')) return false;
      const css=getComputedStyle(el);
      return css.visibility==='visible' && css.opacity!=='0';
    };
    const clean = text => (text||'').trim().replace(/^@+/,'').split(/\n|\s+[·•]\s+|\s+关注$|\s+已关注$/)[0].trim();
    const valid = text => text && text.length<=90 && !/^(关注|已关注|私信|作者|主页|用户|更多|follow|following|profile|instagram|小红书|抖音)$/i.test(text);
    const textOf = el => clean(el.innerText || el.getAttribute('title') || el.getAttribute('aria-label'));
    const path = location.pathname;
    const under = document.elementsFromPoint(fx*innerWidth,fy*innerHeight);
    const media = under.find(el=>el.matches('img,video,canvas')) || hit;
    const excluded = comments+',nav,[role="navigation"],[data-e2e="douyin-navigation"],[class*="comment-item" i],[class*="comment-list" i]';
    const blocked = el => !visible(el) || el.closest(excluded);
    const unique = names => {
      const set = new Set(names.filter(valid));
      return set.size===1 ? [...set][0] : '';
    };
    if (platform==='抖音') {
      // The carousel slide is just the artwork; its author is often a sibling.
      const card = '.discover-video-card-item,.jingxuanVideoCard,.waterfall-videoCardContainer,[data-e2e="feed-active-video"],[data-e2e="feed-video"],[data-e2e="search-card-video"],[data-e2e="user-post-item"],[data-e2e="aweme-item"],article,[role="article"]';
      const boundary = hit.closest(card+', [role="dialog"],.basePlayerContainer') ||
                       media.closest(card+', [role="dialog"]');
      const detail = /^\/(video|note)\/\d+/.test(path);
      const markers = '[data-feed-ad-click-refer="name"],[data-e2e="video-author-name"],[data-e2e="video-author"],[data-e2e="video-info-author"],[data-e2e="search-card-user-unique-id"],[data-e2e="video-user-name"],[data-e2e="aweme-author"],[class*="author-name" i],[class*="authorName" i]';
      const dyName = el => {
        const label = el.querySelector('a[href*="/user/"]') || el;
        const text = textOf(label) || clean(label.querySelector('img')?.alt);
        return text.replace(/的头像$/,'').replace(/\s*[·•]\s*\d+.*$/,'').trim();
      };
      for(let scope=hit;scope;scope=scope.parentElement) {
        const broad=scope.matches('main,body,html,#app,[role="main"],[role="feed"],.jingxuanFeedList');
        if (broad && !detail) break;
        const inside=selector=>[...scope.querySelectorAll(selector)].filter(el=>{
          if (blocked(el) || el.closest('[data-e2e*="desc"],[class*="mention" i]')) return false;
          const own=el.closest(card);
          return !own || own.contains(hit) || own.contains(media);
        });
        const explicit=unique(inside(markers).map(dyName));
        if (explicit) return explicit;
        const links=inside('a[href*="/user/"]').filter(a=>/^(?:www\.)?douyin\.com$/.test(a.hostname) && a.pathname.startsWith('/user/'));
        const link=unique(links.map(dyName));
        if (link && (!broad || !scope.querySelector('nav a[href*="/user/"]'))) return link;
        if (scope.matches('.discover-video-card-item,.jingxuanVideoCard,.waterfall-videoCardContainer')) {
          const user=unique(inside('[data-feed-ad-click-refer="author"],[data-feed-ad-click-refer="nickname"]').map(dyName));
          if (user) return user;
        }
        if (scope===boundary || scope.matches('[data-e2e="video-detail"],.swiper-slide-active,.xgplayer-container,[role="dialog"]')) {
          const handles=inside('span,strong,h1,h2,h3,div').filter(el=>!el.childElementCount &&
            /^@[^@\n]{1,40}$/.test(el.textContent.trim()) && !el.closest('[class*="caption" i],[class*="description" i]'));
          const author=unique(handles.map(dyName));
          if (author) return author;
        }
        if (scope===boundary || broad) break;
      }
      if (!boundary && !location.search.includes('modal_id') && path.startsWith('/user/')) {
        const name = unique([...document.querySelectorAll('[data-e2e="user-info"] h1,[data-e2e="user-name"]')].filter(el=>!blocked(el)).map(textOf));
        if (name) return name;
      }
      if (detail && !hit.closest('[role="dialog"]') && document.querySelectorAll(card).length<=1) {
        const meta=clean(document.querySelector('meta[name="author"]')?.content);
        if (valid(meta)) return meta;
      }
      return '';
    }
    if (platform==='Instagram') {
      const reserved=/^(?:p|reel|reels|explore|accounts|direct|stories|about|notifications|tags|audio|location|web|share|popular|music|tv)$/i;
      const handle = s => /^[a-z0-9._]{1,30}$/i.test(s||'') && !reserved.test(s) && /[a-z0-9_]/i.test(s);
      const account = a => {
        if (!/(^|\.)instagram\.com$/.test(a.hostname)) return '';
        const user=a.pathname.match(/^\/([a-z0-9._]{1,30})(?:\/(?:p|reel)\/[^/]+)?\/?$/i)?.[1];
        return handle(user) ? user : '';
      };
      const postSelector='article,[role="article"]';
      const post=hit.closest(postSelector) || media.closest(postSelector);
      const modal=hit.closest('[role="dialog"]');
      const rect=media.getBoundingClientRect();
      const byline = el => {
        const label = el.getAttribute('alt') || el.getAttribute('aria-label') || '';
        const user = label.match(/^([\w.]+)(?:的头像|的個人檔案相片|['’]s profile picture)/i)?.[1] ||
          label.match(/^profile picture of ([\w.]+)/i)?.[1];
        return handle(user) ? user : '';
      };
      const story = path.match(/^\/stories\/([a-z0-9._]{1,30})\//i);
      if (story && story[1]!=='highlights') return story[1];
      for(let scope=hit;scope&&!scope.matches('main,body,html,#app,[role="main"],[role="feed"]');scope=scope.parentElement) {
        if (!post && scope.querySelectorAll(postSelector).length>1) break;
        const links=[...scope.querySelectorAll('a[href],img[alt],[aria-label]')].filter(el=>{
          if (blocked(el) || el.closest('blockquote,[data-testid*="like" i],footer,h1')) return false;
          const owner=el.closest(postSelector);
          if (owner && owner!==post) return false;
          const r=el.getBoundingClientRect();
          if (el.closest('header')) return true;
          if (r.top>rect.top+Math.min(64,rect.height*0.25) || r.bottom<rect.top-155) return false;
          return r.right>=rect.left-8 && r.left<=rect.right+8;
        });
        for (const el of links) {
          const linked=el.matches('a[href]') ? account(el) : '';
          if (linked && (el.closest('header') || el.querySelector('img') || textOf(el).toLowerCase()===linked.toLowerCase())) return linked;
          const alt=byline(el);
          if (alt) return alt;
        }
        // Some bylines have plain text beside the date instead of an account link.
        for (const el of scope.querySelectorAll('header span,span[dir="auto"],strong')) {
          if (el.childElementCount || blocked(el) || el.closest('footer,h1,a,ul,ol')) continue;
          const r=el.getBoundingClientRect();
          if (r.bottom<rect.top-130 || r.top>rect.top+40 || r.right<rect.left || r.left>rect.right) continue;
          const line=el.parentElement?.innerText || '';
          const name=textOf(el);
          if (handle(name) && line.trim().startsWith(name) &&
              (el.parentElement.querySelector('time') || /[·•]\s*\d+\s*(?:秒|分|小时|天|周|[smhdw]\b)/i.test(line))) return name;
        }
        if (scope===post || scope===modal) break;
      }
      const owner=path.match(/^\/([a-z0-9._]{1,30})\/(?:p|reel)\//i)?.[1];
      if (handle(owner)) return owner;
      if (!modal && /^\/[a-z0-9._]{1,30}\/?$/i.test(path)) {
        const user=path.split('/')[1];
        if (handle(user) && [...document.querySelectorAll('main header h1,main header h2')].some(el=>visible(el)&&textOf(el)===user)) return user;
      }
      if (!modal && /^\/(p|reel)\//.test(path) && document.querySelectorAll(postSelector).length<=1) {
        const title = document.querySelector('meta[property="og:title"]')?.content || '';
        const user=title.match(/\(@([a-z0-9._]{1,30})\)/i)?.[1];
        if (handle(user)) return user;
      }
      return '';
    }
    const isPost = '.note-item,.note-container,#noteContainer,.note-detail,article,[data-testid="note-card"]';
    const modal = hit.closest('[role="dialog"],.note-detail-mask');
    const post = hit.closest(isPost);
    let root = post || modal;
    if (!root) {
      for(let node=hit;node && !node.matches('main,body,html,#app,[role="main"],[role="feed"]');node=node.parentElement) {
        if (node.querySelector(isPost)) break;
        if (node.querySelector('.author-wrapper,.author-container,.author .name,.author .username')) { root=node; break; }
      }
    }
    if (root) {
      for (const selector of ['.author-wrapper .username','.author .name','.author .username','.author-container .username','.author-wrapper a[href*="/user/profile/"]','.author a[href*="/user/profile/"]','header a[href*="/user/profile/"]']) {
        const nodes=[...root.querySelectorAll(selector)].filter(el=>visible(el) && !el.closest(comments) && (el.closest(isPost)===post || !el.closest(isPost)));
        const name=unique(nodes.map(textOf));
        if(name) return name;
      }
    }
    if (!modal && hit.closest('main,[role="main"],#app')) {
      const profile = path.startsWith('/user/profile/') ? '.user-info .user-name,.user-page .user-name' : '';
      if (profile && !location.search.includes('modal_id')) {
        const name=textOfSafe(document.querySelector(profile));
        if (valid(name)) return name;
      }
    }
    function textOfSafe(el) { return visible(el) ? textOf(el) : ''; }
    // Only use document metadata on a single-post page, never a feed or another open dialog.
    if (!/^\/((explore)|(discovery\/item))\/[a-z0-9]+/i.test(path) || modal || document.querySelectorAll(isPost).length>1) return '';
    const meta=clean(document.querySelector('meta[name="author"]')?.content);
    return valid(meta) ? meta : '';
    """#
}

extension ImageWebView {
    func saveStem(at point:NSPoint) async -> String? {
        guard let platform = MediaAuthor.platform(url) else { return nil }
        return await author(at:point)?.fileStem ?? (platform + "-未识别")
    }

    func author(at point:NSPoint) async -> MediaAuthor? {
        let page = url
        guard bounds.contains(point), let platform = MediaAuthor.platform(page) else { return nil }
        let value = try? await callAsyncJavaScript(MediaAuthor.script,arguments:[
            "fx":point.x/bounds.width, "fy":isFlipped ? point.y/bounds.height : 1-point.y/bounds.height,
            "platform":platform
        ],in:nil,contentWorld:.defaultClient)
        guard page == url, let raw = value as? String else { return nil }
        return MediaAuthor(platform:platform,raw:raw)
    }
}
