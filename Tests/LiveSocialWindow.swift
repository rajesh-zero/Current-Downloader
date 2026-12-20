// Launch only isolated, signed-out views. Do not enter credentials in automated tests.
import WebKit
import AppKit
@main struct LiveWindow {
    @MainActor static func main() async throws {
        SocialAccess.preferences = UserDefaults(suiteName:"local.current.tests." + UUID().uuidString)!
        SocialAccess.preferences.set(false,forKey:"rememberSites")
        _ = NSApplication.shared
        for link in ["https://www.facebook.com/","https://www.instagram.com/"] {
            let site = SocialSite.match(link)!
            let browser = SocialBrowser(site:site,link:link)
            let w = NSWindow(contentRect:NSRect(x:0,y:0,width:780,height:530),styleMask:[.titled],backing:.buffered,defer:false)
            w.contentView = browser.web
            w.orderBack(nil)
            browser.web.load(URLRequest(url:browser.original))
            for _ in 0..<160 {
                try await Task.sleep(for:.milliseconds(150))
                if !browser.web.isLoading && !browser.host.isEmpty { break }
            }
            print(site.title, browser.host, browser.message, browser.web.title ?? "no title")
            precondition(browser.web.configuration.websiteDataStore.isPersistent == false)
            precondition(SocialSite.match(browser.web.url?.absoluteString ?? "") == site && !browser.host.isEmpty)
            if CommandLine.arguments.contains("--inspect") {
                var result: (String, String)?
                await browser.use(player:false) { result = ($0,$1) }
                if let (page, id) = result {
                    let data = try SocialAccess.payload(["url":page,"action":"inspect"], link:page, grant:id)
                    let resources = URL(fileURLWithPath:"Current.app/Contents/Resources")
                    let worker = Process(), input = Pipe(), output = Pipe()
                    worker.executableURL = resources.appending(path:"runtime/bin/python")
                    worker.arguments = ["-IB",resources.appending(path:"worker.py").path]
                    worker.standardInput = input
                    worker.standardOutput = output
                    worker.standardError = FileHandle.nullDevice
                    try worker.run()
                    try input.fileHandleForWriting.write(contentsOf:data)
                    try input.fileHandleForWriting.close()
                    let response = output.fileHandleForReading.readDataToEndOfFile()
                    let decoded = try JSONSerialization.jsonObject(with:response) as? [String:Any]
                    print(site.title, decoded?["heights"] as? [Int] ?? [], decoded?["error"] as? String ?? "Use Page passed")
                } else { print(browser.message) }
            }
            browser.web.stopLoading()
            w.orderOut(nil)
            SocialAccess.forget(site)
        }
    }
}
