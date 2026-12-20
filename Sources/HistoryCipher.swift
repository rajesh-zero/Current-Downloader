import Foundation
import CryptoKit
import Security

enum HistoryCipher {
    enum AccessError: Error { case denied }
    static var item: [String:Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:historyService,
         kSecAttrAccount as String:"queue-v1"]
    }
    #if !SIGNING_TEST
    static let historyService = "local.current.transfers.history"
    #endif

    static func secret(create:Bool) throws -> SymmetricKey {
        let query = item
        var read = query
        read[kSecReturnData as String] = true
        var value: CFTypeRef?
        let result = SecItemCopyMatching(read as CFDictionary,&value)
        if result == errSecSuccess, let bytes = value as? Data, bytes.count == 32 { return SymmetricKey(data:bytes) }
        guard result == errSecItemNotFound, create else { throw AccessError.denied }
        let key = SymmetricKey(size:.bits256)
        var item = query
        item[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(item as CFDictionary,nil) == errSecSuccess else { throw AccessError.denied }
        return key
    }

    static func transform(_ data:Data, position:Int, seal:Bool, key:SymmetricKey) throws -> Data {
        let context = Data(String(position).utf8)
        if seal {
            guard let result = try AES.GCM.seal(data,using:key,authenticating:context).combined else { throw AccessError.denied }
            return result
        }
        return try AES.GCM.open(AES.GCM.SealedBox(combined:data),using:key,authenticating:context)
    }
}
