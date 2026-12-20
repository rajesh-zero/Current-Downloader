#if CURRENT_LOCAL
import Foundation
import Security

// Local builds use private pipes, with no listening socket or raw key exchange.
enum HistoryWire {
    static func requirement(_ id:String) throws -> SecRequirement {
        let rule = "identifier \"\(id)\" and certificate leaf = H\"\(localSigningID)\""
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(rule as CFString,[],&requirement) == errSecSuccess,
              let requirement else { throw HistoryCipher.AccessError.denied }
        return requirement
    }

    static func write(_ data:Data,to handle:FileHandle) throws {
        guard !data.isEmpty, data.count <= 64*1024*1024 else { throw HistoryCipher.AccessError.denied }
        var length = UInt32(data.count).bigEndian
        try handle.write(contentsOf:withUnsafeBytes(of:&length) { Data($0) })
        try handle.write(contentsOf:data)
    }

    static func read(from handle:FileHandle) throws -> Data {
        func exact(_ length:Int) throws -> Data {
            var result = Data()
            while result.count < length {
                guard let chunk = try handle.read(upToCount:length-result.count), !chunk.isEmpty else {
                    throw HistoryCipher.AccessError.denied
                }
                result.append(chunk)
            }
            return result
        }
        let length = try exact(4).reduce(0) { $0 * 256 + Int($1) }
        guard (1...64*1024*1024).contains(length) else { throw HistoryCipher.AccessError.denied }
        return try exact(length)
    }
}

#if !HISTORY_HELPER
final class HistorySession {
    private let process = Process()
    private let input = Pipe(), output = Pipe()

    init(create:Bool) throws {
        let url = Bundle.main.executableURL!.deletingLastPathComponent().appending(path:"CurrentHistory")
        var code: SecStaticCode?
        let requirement = try HistoryWire.requirement(historyHelperID)
        guard SecStaticCodeCreateWithPath(url as CFURL,[],&code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code,[],requirement) == errSecSuccess else {
            throw HistoryCipher.AccessError.denied
        }
        process.executableURL = url
        process.standardInput = input
        process.standardOutput = output
        process.arguments = [create ? "initialize" : "open"]
        _ = fcntl(input.fileHandleForWriting.fileDescriptor,F_SETNOSIGPIPE,1)
        try process.run()
        guard try HistoryWire.read(from:output.fileHandleForReading) == Data([1]) else {
            throw HistoryCipher.AccessError.denied
        }
    }

    func transform(_ data:Data,position:Int,seal:Bool) throws -> Data {
        var request = Data([seal ? 1 : 0])
        var index = UInt64(position).bigEndian
        withUnsafeBytes(of:&index) { request.append(contentsOf:$0) }
        request.append(data)
        try HistoryWire.write(request,to:input.fileHandleForWriting)
        let response = try HistoryWire.read(from:output.fileHandleForReading)
        guard response.first == 1 else { throw HistoryCipher.AccessError.denied }
        return Data(response.dropFirst())
    }
    deinit { try? input.fileHandleForWriting.close() }
}
#endif
#endif
