import WebKit
import AppKit

@main struct SocialFixture {
    @MainActor static func main() async throws {
        SocialAccess.preferences = UserDefaults(suiteName:"local.current.tests." + UUID().uuidString)!
        SocialAccess.preferences.set(false,forKey:"rememberSites")
        _ = NSApplication.shared
        precondition(SocialSite.reelID("https://www.instagram.com/user/reels/abc123/?test=1") == "abc123")
        precondition(SocialSite.reelID("https://www.facebook.com/reel/123/") == "123")
        precondition(SocialSite.reelID("https://www.instagram.com/reels/audio/123/") == nil)
        let page = "https://www.facebook.com/stories/demo/123/"
        let clip = "https://video.example.fbcdn.net/clip.mp4"
        let browser = SocialBrowser(site:.facebook,link:page)
        let web = browser.web
        web.frame = NSRect(x:0,y:0,width:640,height:480)
        let store = web.configuration.websiteDataStore
        precondition(!store.isPersistent)
        for domain in [".facebook.com",".instagram.com"] {
            let cookie = HTTPCookie(properties:[.name:"fixture",.domain:domain,.value:"synthetic",.path:"/",.secure:"TRUE"])!
            await store.httpCookieStore.setCookie(cookie)
        }
        web.loadHTMLString("<meta http-equiv='Content-Security-Policy' content=\"default-src 'none'\"><video aria-hidden='true' preload='none' width=220 height=140></video><video preload='none' width=400 height=250><source src='\(clip)'></video>",baseURL:URL(string:page))
        for _ in 0..<120 {
            try await Task.sleep(for:.milliseconds(50))
            if !web.isLoading && web.url != nil { break }
        }
        for service in [SocialSite.facebook, .instagram] {
            let origin = service == .facebook ? page : "https://www.instagram.com/stories/demo/123/"
            let serviceStore = SocialAccess.store(service)
            let fixture = HTTPCookie(properties:[.name:service == .facebook ? "c_user" : "sessionid",.domain:"." + service.rawValue,.value:"testonly",.path:"/",.secure:"TRUE"])!
            await serviceStore.httpCookieStore.setCookie(fixture)
            let session = await SocialAccess.existingSession(service)
            precondition(session.contains { $0.value == "testonly" })
            let reel = "https://www." + service.rawValue + "/reel/123/"
            let restored = await SocialAccess.restore(reel)
            precondition(restored.flatMap { SocialAccess.grants[$0] }?.page == reel)
            let automatic = SocialBrowser(site:service,link:origin,automatic:true)
            precondition(automatic.web.configuration.websiteDataStore === serviceStore)
            automatic.web.loadHTMLString("<meta http-equiv='Content-Security-Policy' content=\"default-src 'none'\"><video aria-hidden='true' preload='none' width=220 height=140></video><video preload='none' width=400 height=250><source src='\(clip)'></video>",baseURL:URL(string:origin))
            let found = await automatic.storySource(attempts:15)
            precondition(found == clip)
            automatic.web.loadHTMLString("<video width=400 height=250 src='\(clip)' preload='none'></video>",baseURL:URL(string:origin+"other/"))
            try await Task.sleep(for:.milliseconds(350))
            let changed = await automatic.storySource(attempts:2)
            precondition(changed == nil)
            await serviceStore.httpCookieStore.deleteCookie(fixture)
        }
        print("Automatic selection, session reuse and changed Story checks passed")
        var chosen = ""
        await browser.use(player:true) { _,id in chosen = id }
        guard let grant = SocialAccess.grants[chosen] else { fatalError("Story selection: " + browser.message) }
        precondition(grant.video == clip && grant.cookies.isEmpty)
        let request = ["action":"inspect","url":page]
        let body = try SocialAccess.payload(request,link:page,grant:chosen)
        precondition(!String(decoding:body,as:UTF8.self).contains("synthetic"))
        let cookies = await store.httpCookieStore.allCookies()
        let grantID = SocialAccess.authorize(page:page,cookies:cookies,video:nil)!
        let pageGrant = SocialAccess.grants[grantID]!
        precondition(pageGrant.cookies.count == 1 && pageGrant.cookies[0]["domain"] == ".facebook.com")
        let signed = try SocialAccess.payload(request,link:page,grant:grantID)
        precondition(String(decoding:signed,as:UTF8.self).contains("synthetic"))
        precondition((try? SocialAccess.payload(request,link:"https://www.instagram.com/",grant:chosen)) == nil)
        SocialAccess.forget(.facebook)
        precondition((try? SocialAccess.payload(request,link:page,grant:chosen)) == nil)
        print("Isolated WebKit session, Story selection, site boundaries and clear session passed")
    }
}
