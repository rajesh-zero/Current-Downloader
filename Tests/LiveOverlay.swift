// Standalone integration test. Run with swift Tests/LiveOverlay.swift from the repository.
import Cocoa
import WebKit

@MainActor final class OverlayProbe: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    let web: WKWebView
    var expected: URL?
    let pages = ["https://www.youtube.com/watch?v=jNQXAC9IVRw",
                 "https://www.w3schools.com/html/html5_video.asp",
                 "https://www.w3.org/2010/05/video/mediaevents.html"]
    var index = 0
    var started = Date()

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.mediaTypesRequiringUserActionForPlayback = .all
        let browserStub = """
        const browser = { storage: {local:{get:async () => ({})}, onChanged:{addListener(){}}} };
        """
        let resources = "Current.app/Contents/PlugIns/CurrentSafari.appex/Contents/Resources/"
        let script = ["media-rules.js", "video.js"].map {
            try! String(contentsOfFile:resources + $0,encoding:.utf8)
        }.joined(separator:"\n")
        let probe = """
        const timer = setInterval(() => {
          const v = [...document.querySelectorAll(location.hostname==="www.youtube.com"?"#movie_player video":"video")].find(v=>v.offsetWidth>=220 && v.offsetHeight>=110);
          if (!v) {
            if ((window.waits=(window.waits||0)+1)===100) webkit.messageHandlers.result.postMessage("FAIL "+location.hostname+" "+document.title+" videos="+document.querySelectorAll("video").length);
            return;
          }
          if (window.checkingOverlay) return;
          window.checkingOverlay=true;
          if (!v.closest('#movie_player')) v.scrollIntoView({block:'center'});
          setTimeout(()=>{
            const r = (v.closest("#movie_player") || v).getBoundingClientRect();
            document.dispatchEvent(new PointerEvent('pointermove',{clientX:r.left+r.width/2,clientY:r.top+r.height/2}));
            setTimeout(()=>{
              const overlay = [...document.documentElement.children].find(el=>el.style.zIndex==='2147483647');
              const o = overlay?.getBoundingClientRect();
              const inside = !!o && o.top >= (document.querySelector("ytd-masthead")?.getBoundingClientRect().bottom || 0) && document.elementFromPoint(o.left+10,o.top+10)===overlay && o.width===56 && o.height===28 && o.right<=r.right+2 && o.left>=r.left-2 && o.top>=r.top && o.bottom<=r.bottom;
              if (!inside && (window.retries=(window.retries||0)+1)<4) { window.checkingOverlay=false; return; }
              clearInterval(timer);
              webkit.messageHandlers.result.postMessage((inside ? 'PASS' : 'FAIL')+' '+JSON.stringify({video:[Math.round(r.width),Math.round(r.height)],button:[o?.width,o?.height],x:o?.left+16,y:o?.top+o?.height/2,page:location.hostname,player:v.closest("#movie_player")!==null}));
            },400);
          },1200);
        },250);
        """
        config.userContentController.addUserScript(WKUserScript(source:browserStub+"\n"+script+"\n"+probe,injectionTime:.atDocumentEnd,forMainFrameOnly:true,in:.defaultClient))
        web = WKWebView(frame:NSRect(x:0,y:0,width:1100,height:820),configuration:config)
        super.init()
        config.userContentController.add(self,contentWorld:.defaultClient,name:"result")
        web.navigationDelegate = self
    }
    func run() {
        started = Date()
        expected = URL(string:pages[index])
        web.load(URLRequest(url:expected!))
    }
    func userContentController(_ userContentController:WKUserContentController,didReceive message:WKScriptMessage) {
        guard let msg = message.body as? String else { exit(2) }
        print(pages[index],msg);fflush(stdout)
        guard msg.hasPrefix("PASS") else { exit(1) }
        if CommandLine.arguments.contains("--interactive") { return }
        guard let values = try? JSONSerialization.jsonObject(with:Data(msg.dropFirst(5).utf8)) as? [String:Any],
              let x = values["x"] as? CGFloat, let y = values["y"] as? CGFloat,
              let window = web.window else { exit(4) }
        func click() {
            let point = web.convert(NSPoint(x:x, y:web.isFlipped ? y : web.bounds.height-y), to:nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = NSEvent.mouseEvent(with:type, location:point, modifierFlags:[], timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
                if type == .leftMouseDown { web.mouseDown(with:event) } else { web.mouseUp(with:event) }
            }
        }
        if index == 0 {
            web.takeSnapshot(with:nil) { image, _ in
                if let data = image?.tiffRepresentation, let png = NSBitmapImageRep(data:data)?.representation(using:.png,properties:[:]) {
                    try? png.write(to:URL(fileURLWithPath:".build/youtube-overlay.png"))
                }
                click()
            }
        } else { click() }
    }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if let url = action.request.url, url.scheme == "currentdl" {
            decisionHandler(.cancel)
            let items = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems ?? []
            let targets = [pages[0], "https://www.w3schools.com/html/mov_bbb.mp4", "https://media.w3.org/2010/05/sintel/trailer.mp4"]
            guard let title = items.first(where:{ $0.name == "title" })?.value, !title.isEmpty,
                  title == webView.title?.trimmingCharacters(in:.whitespacesAndNewlines),
                  url.host == "add", items.contains(where: { $0.name == "mode" && $0.value == "media" }),
                  items.first(where: { $0.name == "url" })?.value == targets[index] else { print("Incorrect handoff"); exit(5) }
            print("PASS media handoff",targets[index],title); fflush(stdout)
            if CommandLine.arguments.contains("--interactive") {
                NSWorkspace.shared.open(url)
                DispatchQueue.main.asyncAfter(deadline:.now()+1) { exit(0) }
            } else {
                index += 1
                if index == pages.count { exit(0) }
                run()
            }
            return
        }
        decisionHandler(.allow)
    }
    func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error) {
        print(error);exit(2)
    }
}
MainActor.assumeIsolated {
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let test = OverlayProbe()
let fixture = NSWindow(contentRect:test.web.frame,styleMask:[.titled],backing:.buffered,defer:false)
fixture.title = "Current · Live WebKit overlay check"
fixture.contentView=test.web
if CommandLine.arguments.contains("--interactive") {
    app.setActivationPolicy(.regular)
    fixture.center()
    fixture.makeKeyAndOrderFront(nil)
    app.activate(ignoringOtherApps:true)
} else { fixture.orderBack(nil) }
test.run()
Timer.scheduledTimer(withTimeInterval:1,repeats:true) { _ in
    MainActor.assumeIsolated {
        if Date().timeIntervalSince(test.started)>(CommandLine.arguments.contains("--interactive") ? 180 : 40) { print("Timeout",test.pages[test.index]); exit(3) }
    }
}
app.run()
}
