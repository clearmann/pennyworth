import Foundation
import Security

protocol TranslationSecretStoring: AnyObject, Sendable {
    func apiKey() throws -> String?
    func setAPIKey(_ apiKey: String) throws
    func deleteAPIKey() throws
}

final class KeychainTranslationSecretStore: TranslationSecretStoring, @unchecked Sendable {
    private let service: String
    private let account: String

    init(
        service: String = "com.clearmann.pennyworth.translation",
        account: String = "openai-compatible-api-key"
    ) {
        self.service = service
        self.account = account
    }

    func apiKey() throws -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw TranslationError.keychainFailure(status)
        }
        guard let data = item as? Data, let value = String(data: data, encoding: .utf8) else {
            return nil
        }
        return value
    }

    func setAPIKey(_ apiKey: String) throws {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try deleteAPIKey()
            return
        }
        let encoded = Data(trimmed.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: encoded,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        if updateStatus == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = encoded
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw TranslationError.keychainFailure(addStatus)
            }
            return
        }
        throw TranslationError.keychainFailure(updateStatus)
    }

    func deleteAPIKey() throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw TranslationError.keychainFailure(status)
        }
    }
}

final class InMemoryTranslationSecretStore: TranslationSecretStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var storedKey: String?

    init(initialAPIKey: String? = nil) {
        self.storedKey = initialAPIKey
    }

    func apiKey() throws -> String? {
        lock.lock()
        defer { lock.unlock() }
        return storedKey
    }

    func setAPIKey(_ apiKey: String) throws {
        lock.lock()
        defer { lock.unlock() }
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        storedKey = trimmed.isEmpty ? nil : trimmed
    }

    func deleteAPIKey() throws {
        lock.lock()
        defer { lock.unlock() }
        storedKey = nil
    }
}
