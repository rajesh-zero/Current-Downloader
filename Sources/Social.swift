import SwiftUI
import WebKit

enum SocialSite: String, Identifiable {
    case facebook = "facebook.com", instagram = "instagram.com"
    var id: String { rawValue }
    var title: String { self == .facebook ? "Facebook" : "Instagram" }
    static func match(_ link: String) -> SocialSite? {
        guard let u = URL(string:link), u.scheme?.lowercased() == "https",
              u.user == nil, u.password == nil, u.port == nil || u.port == 443,
              let host = u.host?.lowercased() else { return nil }
        switch host {
        case "www.facebook.com","m.facebook.com","facebook.com","fb.watch","www.fb.watch","web.facebook.com": return .facebook
        case "instagram.com","www.instagram.com","m.instagram.com": return .instagram
        default: return nil
        }
    }
    static func storyPath(_ link:String) -> [String]? {
        guard match(link) != nil, let url = URL(string:link) else { return nil }
        let parts = url.path.split(separator:"/").map(String.init)
        guard (2...3).contains(parts.count), parts.first == "stories",
              parts.dropFirst().allSatisfy({ $0.range(of:"^[a-zA-Z0-9._=-]+$",options:.regularExpression) != nil && $0 != "." && $0 != ".." })
        else { return nil }
        return parts
    }
    static func isMediaPage(_ link:String) -> Bool {
        guard let site = match(link), let url = URL(string:link) else { return false }
        if storyPath(link) != nil { return true }
        let path = url.path
        if site == .facebook {
            if ["/watch","/watch/","/video.php","/story.php","/permalink.php"].contains(path) { return true }
            if url.host == "fb.watch" || url.host == "www.fb.watch" { return true }
            return path.range(of:"^/(?:[^/]+/)?(?:reels?|videos|posts|share)/.+",options:.regularExpression) != nil
        }
        return path.range(of:"^/(?:[^/]+/)?(?:reels?|p|tv|share)/.+",options:.regularExpression) != nil
    }
    static func reelID(_ link:String) -> String? {
        guard match(link) != nil, let url = URL(string:link) else { return nil }
        let parts = url.path.split(separator:"/")
        guard let i = parts.firstIndex(where:{ $0 == "reel" || $0 == "reels" }),
              i <= 1, i+2 == parts.count, parts[i+1] != "audio" else { return nil }
        return String(parts[i+1])
    }
    func acceptsVideo(_ string: String) -> Bool {
        guard let u = URL(string:string), u.scheme == "https", u.user == nil, u.password == nil,
              u.port == nil || u.port == 443, let host = u.host?.lowercased() else { return false }
        return host.hasSuffix(".fbcdn.net") || (self == .instagram && host.hasSuffix(".cdninstagram.com"))
    }
}

// This object lives only in the current app process. The queue stores an opaque identifier.
@MainActor enum SocialAccess {
    struct Grant {
        let page: String
        let cookies: [[String:String]]
        let video: String?
        let created = Date()
    }
    static var grants = [String:Grant]()
    static var stores = [SocialSite:WKWebsiteDataStore]()
    static var preferences = UserDefaults.standard
    static var remember:Bool { preferences.object(forKey:"rememberSites") as? Bool ?? true }
    private static func profileKey(_ site:SocialSite) -> String { "webProfile." + site.rawValue }
    static func store(_ site: SocialSite) -> WKWebsiteDataStore {
        if let existing = stores[site] { return existing }
        let fresh: WKWebsiteDataStore
        if #available(macOS 14, *), remember {
            let key = profileKey(site)
            let id = preferences.string(forKey:key).flatMap(UUID.init(uuidString:)) ?? UUID()
            preferences.set(id.uuidString,forKey:key)
            fresh = WKWebsiteDataStore(forIdentifier:id)
        } else {
            fresh = WKWebsiteDataStore.nonPersistent()
        }
        stores[site] = fresh
        return fresh
    }
    static func existingSession(_ site:SocialSite) async -> [HTTPCookie] {
        guard stores[site] != nil || (remember && preferences.string(forKey:profileKey(site)) != nil) else { return [] }
        let store = store(site)
        let cookies = await store.httpCookieStore.allCookies()
        guard stores[site] === store, cookies.contains(where: {
            $0.name == (site == .facebook ? "c_user" : "sessionid") &&
            ($0.domain == site.rawValue || $0.domain.hasSuffix("." + site.rawValue)) &&
            ($0.expiresDate ?? .distantFuture) > Date()
        }) else { return [] }
        return cookies
    }
    static func forget(_ site: SocialSite) {
        // Rotate the identifier first so a fast re-login never reopens a clearing store.
        var old = stores[site]
        if #available(macOS 14, *), old == nil,
           let id = preferences.string(forKey:profileKey(site)).flatMap(UUID.init(uuidString:)) {
            old = WKWebsiteDataStore(forIdentifier:id)
        }
        preferences.removeObject(forKey:profileKey(site))
        stores[site] = nil
        old?.removeData(ofTypes:WKWebsiteDataStore.allWebsiteDataTypes(),modifiedSince:.distantPast) {}
        grants = grants.filter { SocialSite.match($0.value.page) != site }
    }
    static func authorize(page:String, cookies:[HTTPCookie], video:String?) -> String? {
        guard let site = SocialSite.match(page) else { return nil }
        let scoped: [[String:String]] = cookies.compactMap { c in
            let host = c.domain.lowercased()
            guard [site.rawValue, "." + site.rawValue, "www." + site.rawValue, "m." + site.rawValue].contains(host),
                  c.expiresDate.map({ $0 > Date() }) ?? true else { return nil }
            return ["domain":host, "name":c.name, "value":c.value, "path":c.path,
                    "expires":c.expiresDate.map { String(Int($0.timeIntervalSince1970)) } ?? ""]
        }
        let id = UUID().uuidString
        grants[id] = Grant(page:page,cookies:scoped,video:video.flatMap { site.acceptsVideo($0) ? $0 : nil })
        return id
    }
    static func restore(_ link:String) async -> String? {
        guard let site = SocialSite.match(link), SocialSite.isMediaPage(link) else { return nil }
        if SocialSite.storyPath(link) != nil {
            let browser = SocialBrowser(site:site,link:link,automatic:true)
            if let video = await browser.resolveStory(), !Task.isCancelled {
                return authorize(page:link,cookies:[],video:video)
            }
            if site == .facebook { return nil }
        }
        let cookies = await existingSession(site)
        guard !cookies.isEmpty, !Task.isCancelled else { return nil }
        return authorize(page:link,cookies:cookies,video:nil)
    }
    static func payload<T:Encodable>(_ value:T, link:String, grant:String?) throws -> Data {
        let raw = try JSONEncoder().encode(value)
        guard let grant else { return raw + Data([10]) }
        guard let access = grants[grant], access.page == link,
              var object = try JSONSerialization.jsonObject(with:raw) as? [String:Any] else {
            throw NSError(domain:"Current",code:1,userInfo:[NSLocalizedDescriptionKey:"Session ended. Right-click and choose Open in Media to sign in again."])
        }
        if access.video == nil { object["siteCookies"] = access.cookies }
        object["visibleVideo"] = access.video
        return try JSONSerialization.data(withJSONObject:object) + Data([10])
    }
}

@MainActor final class SocialBrowser: NSObject, ObservableObject, WKNavigationDelegate {
    let site: SocialSite
    let web: WKWebView
    let original: URL
    @Published var host = ""
    @Published var message = ""
    init(site:SocialSite, link:String, automatic:Bool = false) {
        self.site = site
        original = URL(string:link)!
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = SocialAccess.store(site)
        if automatic { configuration.mediaTypesRequiringUserActionForPlayback = .all }
        web = WKWebView(frame:NSRect(x:0,y:0,width:800,height:600), configuration:configuration)
        super.init()
        web.navigationDelegate = self
    }
    func signIn() {
        let route = site == .facebook ? "/login/" : "/accounts/login/"
        web.load(URLRequest(url:URL(string:"https://www." + site.rawValue + route)!))
    }
    func webView(_ webView:WKWebView, decidePolicyFor action:WKNavigationAction, decisionHandler:@escaping(WKNavigationActionPolicy)->Void) {
        if action.targetFrame?.isMainFrame == false { decisionHandler(.allow); return }
        guard let url = action.request.url, SocialSite.match(url.absoluteString) == site else {
            message = "Only " + site.title + " pages can open here."
            decisionHandler(.cancel); return
        }
        decisionHandler(.allow)
    }
    func webView(_ webView:WKWebView, didCommit navigation:WKNavigation!) {
        host = webView.url?.host ?? ""
        message = ""
    }
    func webView(_ webView:WKWebView, didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error) {
        if (error as NSError).code != NSURLErrorCancelled { message = error.localizedDescription }
    }
    static let playerScript = """
    (() => {
      const candidates = [...document.querySelectorAll('video')].filter(v => {
        const r = v.getBoundingClientRect(), s = getComputedStyle(v);
        return !v.mediaKeys && !v.error && r.width > 100 && r.height > 80 &&
          r.bottom > 0 && r.right > 0 && r.top < innerHeight && r.left < innerWidth &&
          s.visibility !== 'hidden' && s.opacity !== '0';
      });
      const visible = candidates.filter(v => {
        const r = v.getBoundingClientRect();
        const area = (Math.min(r.right,innerWidth)-Math.max(r.left,0)) *
                     (Math.min(r.bottom,innerHeight)-Math.max(r.top,0));
        return area >= r.width*r.height*0.45 && !v.closest('[aria-hidden="true"]');
      });
      const active = visible.filter(v => !v.paused && !v.ended);
      const v = active.length === 1 ? active[0] : visible.length === 1 ? visible[0] : null;
      if (!v && document.querySelector('video')) return '';
      const sources = v ? [v.currentSrc, v.src, ...Array.from(v.querySelectorAll('source'), n => n.src)] : [];
      const direct = sources.find(src => src?.startsWith('https://'));
      if (direct) return direct;
      // Accept page metadata only for a matching canonical video, never the surrounding feed.
      const canonical = document.querySelector('link[rel="canonical"]')?.href;
      if (!canonical || new URL(canonical).pathname !== location.pathname || !/\\/(stories|reel|videos|p)\\//.test(location.pathname)) return '';
      const meta = document.querySelector('meta[property="og:video:secure_url"],meta[property="og:video:url"],meta[property="og:video"]');
      return meta?.content || '';
    })()
    """
    private func visibleSource() async -> String? {
        await withCheckedContinuation { continuation in
            web.evaluateJavaScript(Self.playerScript, in:nil, in:.defaultClient) { result in
                continuation.resume(returning:(try? result.get()) as? String)
            }
        }
    }

    // Only accept a player on the requested story, including after a client-side navigation.
    func storySource(attempts:Int = 40) async -> String? {
        guard let target = SocialSite.storyPath(original.absoluteString) else { return nil }
        for _ in 0..<attempts {
            guard !Task.isCancelled, SocialAccess.stores[site] === web.configuration.websiteDataStore else { return nil }
            if let page = web.url, SocialSite.match(page.absoluteString) == site {
                if let current = SocialSite.storyPath(page.absoluteString) {
                    guard current.starts(with:target) else {
                        message = "The Story changed. Reopen the original link."
                        return nil
                    }
                    if let source = await visibleSource(), site.acceptsVideo(source),
                       web.url == page, !Task.isCancelled { return source }
                } else if page.path.contains("login") || page.path.contains("checkpoint") || page.path.contains("challenge") {
                    message = "Sign in to " + site.title + " to access this Story."
                    return nil
                }
            }
            do { try await Task.sleep(for:.milliseconds(250)) } catch { return nil }
        }
        return nil
    }

    func resolveReel() async -> String? {
        guard let target = SocialSite.reelID(original.absoluteString) else { return nil }
        defer { web.stopLoading(); web.pauseAllMediaPlayback() }
        web.load(URLRequest(url:original))
        for _ in 0..<24 {
            guard !Task.isCancelled, SocialAccess.stores[site] === web.configuration.websiteDataStore else { return nil }
            if let page = web.url, SocialSite.match(page.absoluteString) == site,
               SocialSite.reelID(page.absoluteString) == target,
               let source = await visibleSource(), site.acceptsVideo(source), web.url == page { return source }
            do { try await Task.sleep(for:.milliseconds(250)) } catch { return nil }
        }
        return nil
    }

    func resolveStory() async -> String? {
        guard SocialSite.storyPath(original.absoluteString) != nil else { return nil }
        defer { web.stopLoading(); web.pauseAllMediaPlayback() }
        web.load(URLRequest(url:original))
        return await storySource()
    }

    func use(player:Bool, completion:@escaping(String,String)->Void) async {
        guard let page = web.url, SocialSite.match(page.absoluteString) == site,
              !web.isLoading, !page.path.contains("login"), !page.path.contains("checkpoint"),
              !page.path.contains("challenge") else { message = "Finish signing in and open the video first."; return }
        var video: String?
        let facebookStory = site == .facebook && page.path.hasPrefix("/stories/")
        if player || facebookStory {
            video = await visibleSource()
            guard let video, site.acceptsVideo(video) else {
                message = facebookStory ? "Play one Story first. Facebook may not expose a downloadable video for this Story." : "No single direct video found. Play one clip, or choose Use Page."
                return
            }
        }
        let cookies = video == nil ? await web.configuration.websiteDataStore.httpCookieStore.allCookies() : []
        guard web.url == page, let id = SocialAccess.authorize(page:page.absoluteString,cookies:cookies,video:video) else {
            message = "The page changed. Select the video again."; return
        }
        completion(page.absoluteString,id)
    }
}

struct LoginWebView: NSViewRepresentable {
    let web:WKWebView
    func makeNSView(context:Context) -> WKWebView { web }
    func updateNSView(_ view:WKWebView, context:Context) {}
    static func dismantleNSView(_ view:WKWebView, coordinator:()) { view.stopLoading(); view.pauseAllMediaPlayback() }
}

struct SocialSheet: View {
    @StateObject var browser:SocialBrowser
    @Environment(\.dismiss) var dismiss
    let automatic: Bool
    let selected:(String,String)->Void
    private typealias SheetState<T> = SwiftUI.State<T>
    @SheetState private var choosing = false
    func choose(_ player:Bool) {
        if choosing { return }
        choosing = true
        Task {
            await browser.use(player:player) { page,id in selected(page,id); dismiss() }
            choosing = false
        }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Button { browser.web.goBack() } label: { Image(systemName:"chevron.left") }
                Button("Sign In") { browser.signIn() }
                Button("Original Link") { browser.web.load(URLRequest(url:browser.original)) }
                Label(browser.host,systemImage:"lock").lineLimit(1)
                Spacer()
                Button("Clear Session") { SocialAccess.forget(browser.site); selected("",""); dismiss() }
            }
            Text("Current checks \(browser.site.title) media automatically. \(SocialAccess.remember ? "Sign-in is remembered on this Mac until it expires or you clear it." : "Sign-in ends when you quit Current.")").font(.caption).foregroundStyle(.secondary)
            LoginWebView(web:browser.web)
                .onAppear { if browser.web.url == nil { browser.web.load(URLRequest(url:browser.original)) } }
                .task {
                    let original = browser.original.absoluteString
                    guard automatic, SocialSite.isMediaPage(original) else { return }
                    var waiting = (await SocialAccess.existingSession(browser.site)).isEmpty
                    while !Task.isCancelled {
                        do { try await Task.sleep(for:.milliseconds(600)) } catch { return }
                        if browser.web.isLoading || choosing { continue }
                        if waiting {
                            guard !(await SocialAccess.existingSession(browser.site)).isEmpty,
                                  !Task.isCancelled, let page = browser.web.url,
                                  !page.path.contains("checkpoint"), !page.path.contains("challenge"),
                                  !page.path.contains("login") else { continue }
                            waiting = false
                            if page.path != browser.original.path {
                                browser.web.load(URLRequest(url:browser.original))
                                continue
                            }
                        }
                        guard let current = browser.web.url else { continue }
                        if let target = SocialSite.storyPath(original) {
                            guard SocialSite.storyPath(current.absoluteString)?.starts(with:target) == true else { continue }
                            if let video = await browser.storySource(attempts:1), !Task.isCancelled, !choosing,
                               let id = SocialAccess.authorize(page:original,cookies:[],video:video) {
                                selected(original,id); dismiss(); return
                            }
                            if browser.site == .facebook { continue }
                        }
                        if current.path == browser.original.path && !Task.isCancelled {
                            choose(false); return
                        }
                    }
                }
            if !browser.message.isEmpty { Text(browser.message).foregroundStyle(.orange) }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Use Playing Video") { choose(true) }
                Button("Use Page") { choose(false) }.buttonStyle(.borderedProminent)
            }
        }.padding().frame(minWidth:660,idealWidth:800,minHeight:480,idealHeight:630)
    }
}
