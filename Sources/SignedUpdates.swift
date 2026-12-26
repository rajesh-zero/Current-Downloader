import SwiftUI
import CryptoKit

struct SignedRelease: Codable {
    let version, digest, signature: String
    static let publicKey = "8wsl24Q0i01AEpnK35/i/t40fRzYmGzMIHhCtjUmAHU="
    static let releases = "https://github.com/rajesh-zero/Current-Downloader/releases/"
    var filename: String { "Current-\(version)-arm64.dmg" }

    func authentic() -> Bool {
        guard version.range(of:#"^(0|[1-9][0-9]{0,7})(\.(0|[1-9][0-9]{0,7})){2}$"#,options:.regularExpression)?.upperBound == version.endIndex,
              Data(base64Encoded:digest)?.count == 32,
              let raw = Data(base64Encoded:Self.publicKey),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation:raw),
              let sig = Data(base64Encoded:signature) else { return false }
        return key.isValidSignature(sig,for:Data("Current-arm64\n\(version)\n\(digest)\n".utf8))
    }

    func newer(than installed:String) -> Bool {
        authentic() && version.compare(installed,options:.numeric) == .orderedDescending
    }

    func verify(_ file:URL) throws {
        guard authentic() else { throw CocoaError(.fileReadCorruptFile) }
        let input = try FileHandle(forReadingFrom:file)
        defer { try? input.close() }
        var hash = SHA256()
        while let chunk = try input.read(upToCount:1048576), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data:chunk)
        }
        guard Data(hash.finalize()).base64EncodedString() == digest else { throw CocoaError(.fileReadCorruptFile) }
    }
}

@MainActor final class UpdateChecks: ObservableObject {
    static let shared = UpdateChecks()
    @Published var message = "Checks GitHub for a signed Apple Silicon disk image."
    @Published var ready: SignedRelease?
    @Published var busy = false
    private let cache = URL.cachesDirectory.appending(path:"local.current.transfers/updates")
    private let session = URLSession(configuration:.ephemeral)
    private var timer: Timer?

    func schedule() {
        timer?.invalidate()
        guard UserDefaults.standard.bool(forKey:"signedUpdates") else { return }
        timer = Timer.scheduledTimer(withTimeInterval:86400,repeats:true) { _ in
            Task { @MainActor in UpdateChecks.shared.check() }
        }
        check()
    }

    func check() {
        guard !busy else { return }
        busy = true
        message = "Checking for signed updates…"
        Task {
            defer { busy = false }
            do {
                let (data,response) = try await session.data(from:URL(string:SignedRelease.releases+"latest/download/Current-update.json")!)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                    message = "No signed manifest available. Check GitHub Releases manually."
                    return
                }
                guard data.count < 4096, let release = try? JSONDecoder().decode(SignedRelease.self,from:data),
                      release.authentic(), let version = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String
                else { throw CocoaError(.fileReadCorruptFile) }
                guard release.newer(than:version) else { message = "No newer signed release."; return }
                message = "Verifying Current \(release.version)…"
                let file = cache.appending(path:release.filename)
                let fm = FileManager.default
                try fm.createDirectory(at:cache,withIntermediateDirectories:true)
                if fm.fileExists(atPath:file.path) {
                    do { try await Task.detached { try release.verify(file) }.value }
                    catch { try fm.removeItem(at:file) }
                }
                if !fm.fileExists(atPath:file.path) {
                    let url = URL(string:SignedRelease.releases+"download/v"+release.version+"/"+release.filename)!
                    let (tmp,download) = try await session.download(from:url)
                    defer { try? fm.removeItem(at:tmp) }
                    guard (download as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                    try await Task.detached { try release.verify(tmp) }.value
                    try fm.moveItem(at:tmp,to:file)
                }
                ready = release
                message = "Current \(release.version) is ready. Quit Current before replacing the app."
            } catch { message = "Update check failed. " + error.localizedDescription }
        }
    }

    func openInstaller() {
        guard let release = ready, !busy else { return }
        busy = true
        let file = cache.appending(path:release.filename)
        Task {
            defer { busy = false }
            do {
                try await Task.detached { try release.verify(file) }.value
                try await NSWorkspace.shared.open(file,configuration:.init())
            } catch { ready = nil; message = "Cannot open update. " + error.localizedDescription }
        }
    }
}

struct SignedUpdateSettings: View {
    @ObservedObject var updates = UpdateChecks.shared
    @AppStorage("signedUpdates") var automatic = false
    var body: some View {
        Section("App updates") {
            Toggle("Automatically check and download signed updates daily",isOn:$automatic)
                .onChange(of:automatic) { _,_ in updates.schedule() }
            HStack {
                Button("Check Now") { updates.check() }
                if updates.ready != nil { Button("Open Verified Installer") { updates.openInstaller() } }
                Text(updates.message).font(.caption)
            }.disabled(updates.busy)
        }
    }
}
