import Foundation
import Security

/// The index is disposable. A missing device key must never silently replace an existing one.
enum Vault {
    static let fileName = "Library.sqlite"

    static func randomKey() throws -> Data {
        var key = Data(count: 32)
        let status = key.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }
        guard status == errSecSuccess else { throw IndexFailure.locked }
        return key
    }

    static func location() throws -> URL {
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true)
        var directory = base.appendingPathComponent("Retrace", isDirectory: true)
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        let attributes = try manager.attributesOfItem(atPath: directory.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory,
              attributes[.ownerAccountID] as? Int == Int(getuid()) else { throw IndexFailure.locked }
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        guard try directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true
        else { throw IndexFailure.locked }
        return directory.appendingPathComponent(fileName)
    }

    static func key(for url: URL) throws -> Data {
        let match: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "local.retrace.search",
            kSecAttrAccount as String: "library-v1",
            kSecAttrSynchronizable as String: false
        ]
        var query = match
        query[kSecReturnData as String] = true
        var value: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &value)
        if status == errSecSuccess, let key = value as? Data, key.count == 32 { return key }
        guard status == errSecItemNotFound, !FileManager.default.fileExists(atPath: url.path) else {
            throw IndexFailure.locked
        }
        var item = match
        let key = try randomKey()
        item[kSecValueData as String] = key
        item[kSecAttrLabel as String] = "Retrace local search index"
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw IndexFailure.locked }
        return key
    }
}
