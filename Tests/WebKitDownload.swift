import WebKit
import AppKit
@MainActor final class DownloadFixture:NSObject,WKNavigationDelegate,WKDownloadDelegate {
    let web:WKWebView
    let location:URL
    init(folder:URL) {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        web = WKWebView(frame:.zero,configuration:config)
        location = folder
        super.init()
        web.navigationDelegate = self
    }
    func webView(_ webView:WKWebView, decidePolicyFor response:WKNavigationResponse,
                 decisionHandler:@escaping (WKNavigationResponsePolicy)->Void) { decisionHandler(.download) }
    func webView(_ webView:WKWebView,navigationResponse:WKNavigationResponse,didBecome download:WKDownload) {
        download.delegate = self
    }
    func download(_ download:WKDownload,decideDestinationUsing response:URLResponse,suggestedFilename:String,
                  completionHandler:@escaping (URL?)->Void) { completionHandler(location) }
    func downloadDidFinish(_ download:WKDownload) { exit(0) }
    func download(_ download:WKDownload,didFailWithError error:Error,resumeData:Data?) { print(error);exit(2) }
}
MainActor.assumeIsolated {
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let fixture = DownloadFixture(folder:URL(filePath:CommandLine.arguments[2]))
fixture.web.load(URLRequest(url:URL(string:CommandLine.arguments[1])!))
app.run()
}
