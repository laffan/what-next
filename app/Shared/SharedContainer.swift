import Foundation
import Security
import WhatNextCore

/// What the app and its widgets share: the library file and the server connection.
enum SharedContainer {
    static let appGroup = Bundle.main.object(forInfoDictionaryKey: "AppGroup") as? String ?? ""

    private static var directory: URL {
        if !appGroup.isEmpty, let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) { return url }
        // Without the App Group entitlement the app still works; only the widgets have nothing to show.
        return URL.applicationSupportDirectory.appending(path: "WhatNext")
    }

    /// UI tests start with an empty library of their own.
    static let isTesting = ProcessInfo.processInfo.arguments.contains("-uitest")

    static func openLibrary() throws -> Library {
        if isTesting {
            return try Library(url: URL.temporaryDirectory.appending(path: "uitest-\(UUID().uuidString)/Library.sqlite"))
        }
        return try Library(url: directory.appending(path: "Library.sqlite"))
    }

    // MARK: Connection, in the keychain group both targets list in their entitlements

    private static var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "WhatNext", kSecAttrAccount: "connection", kSecUseDataProtectionKeychain: true]
    }

    static var connection: Connection? {
        var result: CFTypeRef?
        let request = query.merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
        guard !isTesting, SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(Connection.self, from: data)
    }

    static func setConnection(_ connection: Connection?) throws {
        SecItemDelete(query as CFDictionary)
        guard let connection else { return }
        let item = query.merging([
            kSecValueData: try JSONEncoder().encode(connection),
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, // Readable by background sync while locked.
        ]) { $1 }
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status), userInfo: [
                NSLocalizedDescriptionKey: "The sign-in could not be saved to the keychain (\(status)). Check the signing team in Xcode.",
            ])
        }
    }
}
