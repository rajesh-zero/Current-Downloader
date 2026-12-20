import SafariServices

final class RequestHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        let reply = NSExtensionItem()
        // No cookies, page data, or native file access are needed for URL handoff.
        reply.userInfo = [SFExtensionMessageKey: ["version": Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? ""]]
        context.completeRequest(returningItems:[reply])
    }
}
