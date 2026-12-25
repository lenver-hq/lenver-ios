import CryptoKit
import Foundation
import Security

actor KeychainCredentialStore: CredentialStoring {
    private let service: String
    private let root: URL
    private let account = "session"
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(service: String, root: URL = .applicationSupportDirectory) {
        self.service = service
        self.root = root
    }

    private var markerKey: String {
        SHA256.hash(data: Data(service.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private var revocationMarker: URL {
        root.appending(path: "signed-out-\(markerKey)")
    }

    private var installationDirectory: URL {
        root.appending(path: "SessionInstallation", directoryHint: .isDirectory)
    }

    private var installationMarker: URL {
        installationDirectory.appending(path: markerKey)
    }

    func hasPreviouslySavedSession() async -> Bool {
        FileManager.default.fileExists(atPath: installationMarker.path)
    }

    func load() async throws -> AuthTokens? {
        do {
            _ = try Data(contentsOf: installationMarker)
        } catch CocoaError.fileReadNoSuchFile {
            // A new container cannot restore a session from a previous installation.
            return nil
        }
        do {
            _ = try Data(contentsOf: revocationMarker)
            return nil
        } catch CocoaError.fileReadNoSuchFile {
            // Only an absent marker permits restoration.
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecReturnData as String: true
        ]

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        switch status {
        case errSecSuccess:
            guard let data = result as? Data else {
                throw KeychainError.invalidData
            }

            do {
                let tokens = try decoder.decode(AuthTokens.self, from: data)
                guard tokens.isValid else { throw KeychainError.invalidData }
                return tokens
            } catch let error as KeychainError {
                throw error
            } catch {
                throw KeychainError.invalidData
            }
        case errSecItemNotFound:
            return nil
        case errSecInteractionNotAllowed:
            throw KeychainError.interactionNotAllowed
        default:
            throw KeychainError.unexpectedStatus(Int32(status))
        }
    }

    func save(_ tokens: AuthTokens) async throws {
        guard tokens.isValid else { throw KeychainError.invalidData }
        let data: Data

        do {
            data = try encoder.encode(tokens)
        } catch {
            throw KeychainError.invalidData
        }

        let needsInstallationMarker: Bool
        do {
            _ = try Data(contentsOf: installationMarker)
            needsInstallationMarker = false
        } catch CocoaError.fileReadNoSuchFile {
            var directory = installationDirectory
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var resourceValues = URLResourceValues()
            resourceValues.isExcludedFromBackup = true
            try directory.setResourceValues(resourceValues)
            needsInstallationMarker = true
        }

        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        var addQuery = baseQuery
        addQuery[kSecAttrAccessible as String] =
            kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        addQuery[kSecValueData as String] = data

        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)

        switch addStatus {
        case errSecSuccess:
            break
        case errSecDuplicateItem:
            let updateStatus = SecItemUpdate(
                baseQuery as CFDictionary,
                [kSecValueData as String: data] as CFDictionary
            )
            guard updateStatus == errSecSuccess else {
                throw keychainError(for: updateStatus)
            }
        case errSecInteractionNotAllowed:
            throw KeychainError.interactionNotAllowed
        default:
            throw keychainError(for: addStatus)
        }
        if needsInstallationMarker {
            try Data().write(to: installationMarker, options: [.atomic, .noFileProtection])
        }
        do { try FileManager.default.removeItem(at: revocationMarker) }
        catch CocoaError.fileNoSuchFile {}
    }

    func delete() async throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data().write(to: revocationMarker, options: [.atomic, .noFileProtection])
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)

        // The marker still blocks restoration if Keychain deletion is temporarily unavailable.
        if status != errSecSuccess && status != errSecItemNotFound { return }
    }

    private func keychainError(for status: OSStatus) -> KeychainError {
        switch status {
        case errSecItemNotFound:
            .itemNotFound
        case errSecInteractionNotAllowed:
            .interactionNotAllowed
        default:
            .unexpectedStatus(Int32(status))
        }
    }
}
