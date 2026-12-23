import CarglanceCore
import Foundation
import LocalAuthentication
import Security

struct ControlPINStore: Sendable {
    enum Failure: LocalizedError {
        case unavailable, missing, cancelled, save, remove

        var errorDescription: String? {
            switch self {
            case .unavailable: "Couldn’t access the control PIN in Keychain. Unlock your iPhone or use manual entry."
            case .missing: "The saved PIN is no longer available. Enter it again on your next command."
            case .cancelled: "Device authentication was cancelled or failed."
            case .save: "Couldn’t save your PIN. Set an iPhone passcode or choose manual PIN entry."
            case .remove: "Couldn’t remove the saved PIN from Keychain. Unlock your iPhone and try again."
            }
        }
    }

    private static let service = "Carglance.controlPIN"
    let scope: VehicleScope

    private static var serviceQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
    }

    private func query(_ mode: ControlPINMode) -> [String: Any] {
        var query = Self.serviceQuery
        query[kSecAttrAccount as String] = scope.value + "." + mode.rawValue
        return query
    }

    func savedMode() throws -> ControlPINMode {
        let context = LAContext()
        context.interactionNotAllowed = true
        for mode in [ControlPINMode.authenticated, .quick] {
            var lookup = query(mode)
            lookup[kSecUseAuthenticationContext as String] = context
            lookup[kSecReturnAttributes as String] = true
            var attributes: CFTypeRef?
            switch SecItemCopyMatching(lookup as CFDictionary, &attributes) {
            case errSecSuccess, errSecInteractionNotAllowed: return mode
            case errSecItemNotFound: continue
            default: throw Failure.unavailable
            }
        }
        return .manual
    }

    func save(_ pin: String, mode: ControlPINMode) throws {
        guard mode != .manual else { throw Failure.save }
        var item = query(mode)
        let protection = kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly
        if mode == .authenticated {
            guard let access = SecAccessControlCreateWithFlags(nil, protection, .userPresence, nil) else {
                throw Failure.save
            }
            item[kSecAttrAccessControl as String] = access
        } else {
            item[kSecAttrAccessible as String] = protection
        }
        item[kSecValueData as String] = Data(pin.utf8)
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw Failure.save }
    }

    @concurrent
    func read(for command: Command, mode: ControlPINMode) async throws -> String {
        let requirement = mode.requirement(for: command, hasSavedPIN: true)
        guard requirement == .authenticateSavedPIN || requirement == .useSavedPIN else { throw Failure.unavailable }
        let context = LAContext()
        context.localizedReason = "Use the saved control PIN to \(command.title.lowercased())"
        context.interactionNotAllowed = requirement == .useSavedPIN
        var lookup = query(mode)
        lookup[kSecUseAuthenticationContext as String] = context
        lookup[kSecReturnData as String] = true
        var result: CFTypeRef?
        switch SecItemCopyMatching(lookup as CFDictionary, &result) {
        case errSecSuccess:
            guard let data = result as? Data, let pin = String(data: data, encoding: .utf8) else { throw Failure.unavailable }
            return pin
        case errSecItemNotFound: throw Failure.missing
        case errSecAuthFailed, errSecUserCanceled: throw Failure.cancelled
        default: throw Failure.unavailable
        }
    }

    func remove() throws {
        for mode in [ControlPINMode.authenticated, .quick] { try Self.delete(query(mode)) }
    }

    static func removeAll() throws { try delete(serviceQuery) }

    private static func delete(_ query: [String: Any]) throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure.remove }
    }
}
