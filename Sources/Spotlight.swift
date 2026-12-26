import CoreSpotlight
import SwiftUI

@MainActor final class DownloadIndex {
    static let shared = DownloadIndex()
    static let domain = "local.current.transfers.history"
    private var previous: [String:String]?
    private var pending: Task<Void,Never>?

    static func titles(_ jobs:[Job]) -> [String:String] {
        var items = [String:String]()
        for job in jobs where job.state == "Completed" && job.missing != true && !job.name.isEmpty {
            items[job.id] = job.name
        }
        return items
    }

    func configure(_ store:QueueStore, enabled:Bool) {
        store.updateIndex = nil
        if enabled {
            store.updateIndex = { [weak self] jobs in self?.refresh(Self.titles(jobs)) }
            store.updateIndex?(store.jobs)
        } else if previous != nil || UserDefaults.standard.bool(forKey:"indexCreated") {
            previous = nil
            refresh([:])
        }
    }

    private func refresh(_ titles:[String:String]) {
        guard previous != titles else { return }
        let old = previous
        previous = titles
        let work = pending
        UserDefaults.standard.set(true,forKey:"indexCreated")
        pending = Task {
            await work?.value
            let index = CSSearchableIndex.default()
            do {
                if let old {
                    let removed = old.keys.filter { titles[$0] == nil }
                    if !removed.isEmpty { try await index.deleteSearchableItems(withIdentifiers:removed) }
                } else {
                    try await index.deleteSearchableItems(withDomainIdentifiers:[Self.domain])
                }
                let additions = titles.compactMap { id,title -> CSSearchableItem? in
                    guard old?[id] != title else { return nil }
                    let attrs = CSSearchableItemAttributeSet(contentType:.item)
                    attrs.title = title
                    return CSSearchableItem(uniqueIdentifier:id,domainIdentifier:Self.domain,attributeSet:attrs)
                }
                if !additions.isEmpty { try await index.indexSearchableItems(additions) }
                if titles.isEmpty && self.previous == titles {
                    UserDefaults.standard.removeObject(forKey:"indexCreated")
                }
            } catch { self.previous = nil }
        }
    }
}

struct SpotlightSettings: View {
    let store: QueueStore
    @AppStorage("spotlightDownloads") var enabled = false
    var body: some View {
        Toggle("Index completed filenames in Spotlight",isOn:$enabled)
            .onChange(of:enabled) { _,value in DownloadIndex.shared.configure(store,enabled:value) }
            .help("Names become searchable outside Current even with encrypted history. Turn off to remove Current’s entries.")
    }
}
