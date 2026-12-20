import Foundation
import Security

@main struct CurrentHistory {
    static func main() {
        do { try serve() } catch { exit(1) }
    }

    static func serve() throws {
        let parent = getppid()
        let attributes = [kSecGuestAttributePid as String:NSNumber(value:parent)]
        var caller: SecCode?
        let requirement = try HistoryWire.requirement(historyParentID)
        guard parent > 1,
              SecCodeCopyGuestWithAttributes(nil,attributes as CFDictionary,[],&caller) == errSecSuccess,
              let caller, SecCodeCheckValidity(caller,[],requirement) == errSecSuccess,
              getppid() == parent else { throw HistoryCipher.AccessError.denied }

        #if SIGNING_TEST
        SecKeychainSetUserInteractionAllowed(false)
        #endif
        let key = try HistoryCipher.secret(create:CommandLine.arguments.last == "initialize")
        try HistoryWire.write(Data([1]),to:.standardOutput)
        while getppid() == parent {
            let request = try HistoryWire.read(from:.standardInput)
            guard request.count >= 9, request[0] <= 1,
                  let position = Int(exactly:request[1..<9].reduce(UInt64(0)) { $0*256+UInt64($1) }),
                  getppid() == parent else { throw HistoryCipher.AccessError.denied }
            let result = try? HistoryCipher.transform(Data(request.dropFirst(9)),position:position,seal:request[0] == 1,key:key)
            try HistoryWire.write(result.map { Data([1]) + $0 } ?? Data([0]),to:.standardOutput)
        }
    }
}
