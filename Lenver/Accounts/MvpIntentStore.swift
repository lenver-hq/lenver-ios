import CryptoKit
import Foundation
import Security

nonisolated struct MvpIntent: Codable, Equatable, Sendable {
    enum Operation: String, Codable, Sendable {
        case opening = "/mvp/account"
        case transaction = "/mvp/transactions"
        case check = "/mvp/checks"
        case recovery = "/mvp/recoveries"
        case audit = "/mvp/audited-changes"
        case legacyTransaction = "/transactions"
    }

    let environment: String
    let principalID: UUID
    let accountID: UUID?
    let operation: Operation
    let key: UUID
    let body: Data
}

nonisolated enum MvpIntentStatus: String, Decodable, Sendable {
    case reserved
    case committed
    case closedNoEffect = "closed_no_effect"
}

nonisolated struct MvpServerIntent: Decodable, Sendable {
    let intentKey: UUID
    let operation: String
    let targetId: UUID?
    let terms: [String: MvpJSONValue]
    let status: MvpIntentStatus

    func restore(environment: String, principalID: UUID) throws -> MvpIntent {
        let operation: MvpIntent.Operation
        switch self.operation {
        case "mvp.account.open": operation = .opening
        case "mvp.transactions.register": operation = .transaction
        case "mvp.check.confirm": operation = .check
        case "mvp.recovery.confirm": operation = .recovery
        case "mvp.audit.confirm": operation = .audit
        case "transactions.create": operation = .legacyTransaction
        default: throw APIError.invalidResponse
        }
        let accountID: UUID?
        if case let .string(value) = terms["accountId"] {
            accountID = UUID(uuidString: value)
        } else {
            accountID = nil
        }
        return MvpIntent(
            environment: environment, principalID: principalID, accountID: accountID,
            operation: operation, key: intentKey, body: try APIClient.freeze(terms)
        )
    }
}

nonisolated enum MvpJSONValue: Codable, Sendable {
    case null
    case bool(Bool)
    case integer(Int64)
    case number(Double)
    case string(String)
    case array([MvpJSONValue])
    case object([String: MvpJSONValue])

    init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() { self = .null }
        else if let decoded = try? value.decode(Bool.self) { self = .bool(decoded) }
        else if let decoded = try? value.decode(Int64.self) { self = .integer(decoded) }
        else if let decoded = try? value.decode(Double.self) { self = .number(decoded) }
        else if let decoded = try? value.decode(String.self) { self = .string(decoded) }
        else if let decoded = try? value.decode([MvpJSONValue].self) { self = .array(decoded) }
        else { self = .object(try value.decode([String: MvpJSONValue].self)) }
    }

    func encode(to encoder: any Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .null: try value.encodeNil()
        case let .bool(item): try value.encode(item)
        case let .integer(item): try value.encode(item)
        case let .number(item): try value.encode(item)
        case let .string(item): try value.encode(item)
        case let .array(item): try value.encode(item)
        case let .object(item): try value.encode(item)
        }
    }
}

actor MvpIntentStore {
    enum StorageError: Error {
        case invalidProtection
        case differentIntent
        case missingProtectedIntent
        case keychain(OSStatus)
    }

    private let root: URL

    init(root: URL = URL.applicationSupportDirectory.appending(path: "MvpIntents", directoryHint: .isDirectory)) {
        self.root = root
    }

    func load(environment: String, principalID: UUID) throws -> MvpIntent? {
        let url = location(environment: environment, principalID: principalID)
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            guard let original = try anchor(at: url) else { return nil }
            // The old format held only a SHA-256 digest, so it cannot reconstruct an intent.
            guard !Self.isLegacyDigest(original) else { throw StorageError.missingProtectedIntent }
            let intent = try decode(original, environment: environment, principalID: principalID)
            try writeProtectedFile(original, at: url)
            return intent
        }
        try verifyProtection(url)
        if try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup != true {
            // A process may have stopped after atomic rename. The parent was
            // excluded before the write, so finishing the file metadata is safe.
            try excludeFromBackup(root)
            try excludeFromBackup(url)
        }
        let intent = try decode(data, environment: environment, principalID: principalID)
        try protectAnchor(for: data, at: url)
        return intent
    }

    func save(_ intent: MvpIntent) throws {
        let url = location(environment: intent.environment, principalID: intent.principalID)
        if let current = try load(environment: intent.environment, principalID: intent.principalID) {
            guard current == intent else { throw StorageError.differentIntent }
            return
        }
        let data = try JSONEncoder().encode(intent)
        try writeProtectedFile(data, at: url)
        try protectAnchor(for: data, at: url)
    }

    private func writeProtectedFile(_ data: Data, at url: URL) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try excludeFromBackup(root)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        try excludeFromBackup(url)
        try verifyProtection(url)
    }

    private func decode(_ data: Data, environment: String, principalID: UUID) throws -> MvpIntent {
        let intent = try JSONDecoder().decode(MvpIntent.self, from: data)
        guard intent.environment == environment, intent.principalID == principalID else {
            throw StorageError.differentIntent
        }
        return intent
    }

    func remove(_ intent: MvpIntent) throws {
        guard let current = try load(environment: intent.environment, principalID: intent.principalID) else { return }
        guard current == intent else { throw StorageError.differentIntent }
        let url = location(environment: intent.environment, principalID: intent.principalID)
        // If removal stops after deleting the anchor, the intact file still blocks a new intent.
        let status = SecItemDelete(anchorQuery(at: url) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw StorageError.keychain(status) }
        try FileManager.default.removeItem(at: url)
    }

    func clear(environment: String, principalID: UUID) throws {
        guard let intent = try load(environment: environment, principalID: principalID) else { return }
        try remove(intent)
    }

    private func anchorQuery(at url: URL) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.ferrari.lenver.mvp-intents",
            kSecAttrAccount as String: url.lastPathComponent
        ]
    }

    private func anchor(at url: URL) throws -> Data? {
        var query = anchorQuery(at: url)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        switch SecItemCopyMatching(query as CFDictionary, &item) {
        case errSecSuccess:
            guard let digest = item as? Data else { throw StorageError.invalidProtection }
            return digest
        case errSecItemNotFound:
            return nil
        case let status:
            throw StorageError.keychain(status)
        }
    }

    private func protectAnchor(for data: Data, at url: URL) throws {
        if let original = try anchor(at: url) {
            if original == data { return }
            guard Self.isLegacyDigest(original), original == Data(SHA256.hash(data: data)) else {
                throw StorageError.differentIntent
            }
            let status = SecItemUpdate(
                anchorQuery(at: url) as CFDictionary,
                [kSecValueData as String: data] as CFDictionary
            )
            guard status == errSecSuccess else { throw StorageError.keychain(status) }
            return
        }
        var query = anchorQuery(at: url)
        query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        query[kSecValueData as String] = data
        let status = SecItemAdd(query as CFDictionary, nil)
        if status == errSecDuplicateItem {
            guard try anchor(at: url) == data else { throw StorageError.differentIntent }
        } else if status != errSecSuccess {
            throw StorageError.keychain(status)
        }
    }

    private static func isLegacyDigest(_ data: Data) -> Bool {
        data.count == SHA256.Digest.byteCount
    }

    private func location(environment: String, principalID: UUID) -> URL {
        let digest = SHA256.hash(data: Data("\(environment)\n\(principalID.uuidString)".utf8))
        return root.appending(path: digest.map { String(format: "%02x", $0) }.joined(), directoryHint: .notDirectory)
    }

    private func excludeFromBackup(_ location: URL) throws {
        var url = location
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
        guard try location.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true else {
            throw StorageError.invalidProtection
        }
    }

    private func verifyProtection(_ url: URL) throws {
        // Simulator accepts the write option but does not report its protection
        // class. The device path verifies the class before any intent is sent.
#if !targetEnvironment(simulator)
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let protection = attributes[.protectionKey]
        guard (protection as? FileProtectionType)?.rawValue == FileProtectionType.complete.rawValue ||
              (protection as? String) == FileProtectionType.complete.rawValue else {
            throw StorageError.invalidProtection
        }
#endif
    }
}
