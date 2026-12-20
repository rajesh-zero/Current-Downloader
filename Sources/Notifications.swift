import AppKit
import UserNotifications

final class DownloadNotifications: NSObject, UNUserNotificationCenterDelegate {
    @MainActor weak var store: QueueStore?
    @MainActor func install(_ queue:QueueStore) {
        store = queue
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let reveal = UNNotificationAction(identifier:"reveal", title:"Show in Finder", options:.foreground)
        let retry = UNNotificationAction(identifier:"retry", title:"Retry Download", options:.authenticationRequired)
        center.setNotificationCategories([
            UNNotificationCategory(identifier:"complete",actions:[reveal],intentIdentifiers:[]),
            UNNotificationCategory(identifier:"failure",actions:[retry],intentIdentifiers:[])
        ])
    }
    func userNotificationCenter(_ center:UNUserNotificationCenter,willPresent notification:UNNotification,
                                withCompletionHandler reply:@escaping (UNNotificationPresentationOptions)->Void) {
        reply([.banner,.sound])
    }
    func userNotificationCenter(_ center:UNUserNotificationCenter,didReceive response:UNNotificationResponse,
                                withCompletionHandler reply:@escaping ()->Void) {
        let id = response.notification.request.identifier
        let action = response.actionIdentifier
        Task { @MainActor in
            defer { reply() }
            guard let store, let job = store.jobs.first(where:{$0.id == id}) else { return }
            if job.state == "Completed" && (action == "reveal" || action == UNNotificationDefaultActionIdentifier) {
                store.reveal(job)
            } else if action == "retry" && job.state == "Failed" {
                store.runNow(job)
            } else if action == UNNotificationDefaultActionIdentifier {
                NSApp.activate(ignoringOtherApps:true)
                NSApp.windows.first(where:{$0.canBecomeMain})?.makeKeyAndOrderFront(nil)
            }
        }
    }
}
