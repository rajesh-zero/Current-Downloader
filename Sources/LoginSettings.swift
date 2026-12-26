import ServiceManagement
import SwiftUI

struct LoginSettings: View {
    @LocalState private var status = SMAppService.mainApp.status
    @LocalState private var failure = ""
    var body: some View {
        Toggle("Open Current at login",isOn:Binding(get:{ status == .enabled || status == .requiresApproval },set:{ enabled in
            do {
                if enabled { try SMAppService.mainApp.register() }
                else { try SMAppService.mainApp.unregister() }
                failure = ""
            } catch { failure = error.localizedDescription }
            status = SMAppService.mainApp.status
        }))
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in
            status = SMAppService.mainApp.status
        }
        if status == .requiresApproval {
            Button("Approve in Login Items…") { SMAppService.openSystemSettingsLoginItems() }
        }
        if !failure.isEmpty { Text(failure).font(.caption).foregroundStyle(.red) }
    }
}
