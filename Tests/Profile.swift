import AppKit
import WebKit

@main struct ProfileFixture {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let suite = "local.current.test.profile." + CommandLine.arguments[1]
        let defaults = UserDefaults(suiteName:suite)!
        SocialAccess.preferences = defaults
        switch CommandLine.arguments[2] {
        case "write":
            let store = SocialAccess.store(.instagram)
            precondition(store.isPersistent)
            let c = HTTPCookie(properties:[.name:"sessionid",.value:"fixture",.domain:".instagram.com",.path:"/",.secure:"TRUE",.expires:Date().addingTimeInterval(120)])!
            await store.httpCookieStore.setCookie(c)
            defaults.synchronize()
            try await Task.sleep(for:.seconds(2))
        case "read":
            let cookies = await SocialAccess.existingSession(.instagram)
            precondition(cookies.contains { $0.value == "fixture" })
            let facebook = await SocialAccess.existingSession(.facebook)
            precondition(facebook.isEmpty)
            SocialAccess.forget(.instagram)
            defaults.synchronize()
            try await Task.sleep(for:.milliseconds(500))
        default:
            let cookies = await SocialAccess.existingSession(.instagram)
            precondition(cookies.isEmpty)
            defaults.removePersistentDomain(forName:suite)
            print("Sign-in survives restart and clears across restart")
        }
    }
}
