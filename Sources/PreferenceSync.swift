import Foundation

/// Explicit allow-list. Never sync URLs, login data, local paths or automation actions.
struct SharedPreferences: Codable, Equatable {
    let profile, format, density, sort:String
    let bitrate:Int
    let trayRate, badge:Bool
    init(_ settings:UserDefaults) {
        profile = settings.string(forKey:"videoProfile") ?? "copy"
        format = settings.string(forKey:"preferredVideoFormat") ?? "mp4"
        density = settings.string(forKey:"rowDensity") ?? "Table"
        sort = settings.string(forKey:"librarySort") ?? "Newest"
        bitrate = settings.object(forKey:"mp3Bitrate") as? Int ?? 192
        trayRate = settings.object(forKey:"trayRate") as? Bool ?? true
        badge = settings.object(forKey:"dockProgress") as? Bool ?? true
    }
    func apply(_ settings:UserDefaults) throws {
        guard ["copy","apple","compact"].contains(profile), ["mp4","mkv","original"].contains(format),
              ["Table","Compact","Comfortable","Detailed","Columns"].contains(density),
              ["Newest","Oldest","Name","Size","Completed","Speed","Upload","Status","Queue order"].contains(sort),
              [128,192,256,320].contains(bitrate) else { throw CocoaError(.fileReadCorruptFile) }
        settings.set(profile,forKey:"videoProfile")
        settings.set(format,forKey:"preferredVideoFormat")
        settings.set(density,forKey:"rowDensity")
        settings.set(sort,forKey:"librarySort")
        settings.set(bitrate,forKey:"mp3Bitrate")
        settings.set(trayRate,forKey:"trayRate")
        settings.set(badge,forKey:"dockProgress")
    }
}

@MainActor final class PreferenceSync {
    private var last:SharedPreferences?
    private var previousPath = ""
    private var previous:Data?
    func refresh(_ settings:UserDefaults) throws {
        let path = settings.string(forKey:"syncFolder") ?? ""
        if previousPath != path { last = nil; previous = nil; previousPath = path }
        guard !path.isEmpty else { return }
        let file = URL(filePath:path).appending(path:"Current-Preferences-v1.json")
        let local = SharedPreferences(settings)
        let existing:Data?
        if FileManager.default.fileExists(atPath:file.path) {
            let values = try file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true, (values.fileSize ?? Int.max) < 4096 else {
                throw CocoaError(.fileReadCorruptFile)
            }
            existing = try Data(contentsOf:file)
        } else { existing = nil }
        if let data = existing, previous != data {
            let remote = try JSONDecoder().decode(SharedPreferences.self,from:data)
            try remote.apply(settings)
            last = remote
            previous = data
        } else if local != last || existing == nil {
            let data = try JSONEncoder().encode(local)
            try data.write(to:file,options:.atomic)
            previous = data
            last = local
        }
    }
}
