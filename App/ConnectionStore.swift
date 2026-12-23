import CarglanceCore
import Foundation
import Security

/// Keeps connection values in this device's Keychain, outside iCloud and backups.
enum ConnectionStore {
    private static var query: [String: Any] { [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "Carglance.connection",
        kSecAttrAccount as String: "current"
    ] }

    static func read() throws -> SavedConnection? {
        var lookup = query
        lookup[kSecReturnData as String] = true
        var result: CFTypeRef?
        switch SecItemCopyMatching(lookup as CFDictionary, &result) {
        case errSecItemNotFound: return nil
        case errSecSuccess: return try (result as? Data).map { try JSONDecoder().decode(SavedConnection.self, from: $0) }
        default: throw VehicleError.invalid("Couldn’t read the saved connection.")
        }
    }

    static func write(_ connection: SavedConnection) throws {
        let values: [String: Any] = [
            kSecValueData as String: try JSONEncoder().encode(connection),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        var status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(values) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw VehicleError.invalid("Couldn’t save the connection.") }
    }

    static func clear() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw VehicleError.invalid("Couldn’t remove the saved connection. Unlock your iPhone and try again.")
        }
    }
}
