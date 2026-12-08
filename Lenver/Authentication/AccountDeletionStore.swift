import Foundation
import Security

nonisolated struct AccountDeletionRecord: Codable, Equatable, Sendable {
    let environment: String
    let requestID: UUID
    let lookupProof: String
    let principalID: UUID
    let familyID: UUID
    var submitted = false
    var proofID: UUID?
    var lastStatus: AccountDeletionStatus?
    var localCleanupComplete = false

    static func make(environment: String, principalID: UUID, familyID: UUID) throws -> AccountDeletionRecord {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = bytes.withUnsafeMutableBytes { buffer in
            SecRandomCopyBytes(kSecRandomDefault, buffer.count, buffer.baseAddress!)
        }
        guard status == errSecSuccess else { throw AccountDeletionStore.StorageError.keychain(status) }
        let proof = Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return AccountDeletionRecord(
            environment: environment,
            requestID: UUID(),
            lookupProof: proof,
            principalID: principalID,
            familyID: familyID
        )
    }
}

actor AccountDeletionStore {
    enum StorageError: Error {
        case keychain(OSStatus)
        case invalidRecord
        case differentRequest
    }

    private let service: String
    private let account = "coordinated-deletion-status-v1"

    init(service: String) { self.service = service }

    func load(environment: String) throws -> AccountDeletionRecord? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        switch SecItemCopyMatching(query as CFDictionary, &item) {
        case errSecSuccess:
            guard let data = item as? Data,
                  let record = try? JSONDecoder().decode(AccountDeletionRecord.self, from: data),
                  record.environment == environment else { throw StorageError.invalidRecord }
            return record
        case errSecItemNotFound:
            return nil
        case let status:
            throw StorageError.keychain(status)
        }
    }

    func save(_ record: AccountDeletionRecord) throws {
        if let current = try load(environment: record.environment), current.requestID != record.requestID {
            throw StorageError.differentRequest
        }
        let data = try JSONEncoder().encode(record)
        var attributes = baseQuery
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        attributes[kSecValueData as String] = data
        let status = SecItemAdd(attributes as CFDictionary, nil)
        if status == errSecDuplicateItem {
            let update = SecItemUpdate(baseQuery as CFDictionary, [kSecValueData as String: data] as CFDictionary)
            guard update == errSecSuccess else { throw StorageError.keychain(update) }
        } else if status != errSecSuccess {
            throw StorageError.keychain(status)
        }
    }

    func remove(requestID: UUID) throws {
        guard let current = try loadAny(), current.requestID == requestID else { return }
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw StorageError.keychain(status) }
    }

    private var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    private func loadAny() throws -> AccountDeletionRecord? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        switch SecItemCopyMatching(query as CFDictionary, &item) {
        case errSecSuccess:
            guard let data = item as? Data,
                  let record = try? JSONDecoder().decode(AccountDeletionRecord.self, from: data) else {
                throw StorageError.invalidRecord
            }
            return record
        case errSecItemNotFound:
            return nil
        case let status:
            throw StorageError.keychain(status)
        }
    }
}
