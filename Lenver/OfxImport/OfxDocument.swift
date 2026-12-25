import Foundation

/// A bounded snapshot. Document URLs and raw files are never retained by Lenver.
nonisolated struct OfxDocument: Identifiable, Sendable {
    let id: UUID
    let name: String
    let source: String
    let receivedAt: Date
}

/// The authenticated context in which a document was accepted.
nonisolated struct OfxDocumentSession: Equatable, Sendable {
    let generation: Int
    let environmentID: String
}

nonisolated struct OfxReceivedDocument: Sendable {
    let document: OfxDocument
    let session: OfxDocumentSession
}

nonisolated enum OfxDocumentReadError: Error, Equatable {
    case unsupportedType, tooLarge, empty, unreadable
}

nonisolated enum OfxImportMessages {
    static func previewFailure(_ error: Error) -> String {
        switch error {
        case OfxDocumentReadError.unsupportedType:
            String(localized: "Choose an OFX file.")
        case OfxDocumentReadError.tooLarge:
            String(localized: "This OFX file is too large to import.")
        case OfxDocumentReadError.empty:
            String(localized: "The OFX file is empty.")
        case OfxImportServiceError.sessionChanged, OfxImportServiceError.environmentMismatch:
            String(localized: "Your session changed. Open the statement again in the current account.")
        case APIError.badRequest(let messages):
            if messages.contains("The document repeats a transaction identifier") {
                String(localized: "The statement repeats a movement identifier. Request a new OFX file from your bank.")
            } else {
                String(localized: "This OFX format is unsupported. Export an XML OFX statement and try again.")
            }
        case APIError.mvpConflict("OFX_SOURCE_CONFLICT"):
            String(localized: "This statement belongs to a different bank account. Choose the matching account.")
        case APIError.mvpConflict("OFX_FITID_CONFLICT"):
            String(localized: "A movement identifier conflicts with an earlier import. Check the statement with your bank.")
        case APIError.mvpConflict("OFX_BASE_UNAVAILABLE"):
            String(localized: "Import is unavailable while the account balance is suspended. Review the account first.")
        case APIError.unauthorized, APIError.reauthenticationRequired:
            String(localized: "Sign in again to review this statement.")
        case APIError.transport, APIError.server, APIError.refreshUnavailable, APIError.rateLimited:
            String(localized: "The statement could not be reviewed right now. Try again later.")
        default:
            String(localized: "The OFX file could not be read. Check that it is a supported OFX file.")
        }
    }
}

nonisolated enum OfxDocumentReader {
    static let maximumFileSize = 65_536

    static func read(at url: URL) throws -> String {
        try Task.checkCancellation()
        guard url.isFileURL, url.pathExtension.lowercased() == "ofx" else {
            throw OfxDocumentReadError.unsupportedType
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        var coordinationError: NSError?
        var result: Result<String, Error>?
        NSFileCoordinator(filePresenter: nil).coordinate(
            readingItemAt: url, options: .withoutChanges, error: &coordinationError
        ) { coordinatedURL in
            result = Result { try readCoordinatedFile(at: coordinatedURL) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw OfxDocumentReadError.unreadable }
        return try result.get()
    }

    private static func readCoordinatedFile(at url: URL) throws -> String {
        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw OfxDocumentReadError.unreadable
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var data = Data()
        while data.count <= maximumFileSize {
            try Task.checkCancellation()
            let remaining = maximumFileSize + 1 - data.count
            guard let chunk = try handle.read(upToCount: min(8_192, remaining)), !chunk.isEmpty else { break }
            data.append(chunk)
        }
        guard data.count <= maximumFileSize else { throw OfxDocumentReadError.tooLarge }
        guard let decoded = String(data: data, encoding: .utf8) else { throw OfxDocumentReadError.unreadable }
        let source = decoded.hasPrefix("\u{FEFF}") ? String(decoded.dropFirst()) : decoded
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw OfxDocumentReadError.empty
        }
        return source
    }
}

/// Only system-delivered copies in this app's Inbox may be removed.
nonisolated enum OfxDeliveredFileCleanup {
    private static var inbox: URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appending(path: "Inbox", directoryHint: .isDirectory)
            .standardizedFileURL.resolvingSymlinksInPath()
    }

    static func removeCopy(at url: URL) {
        guard url.isFileURL, url.pathExtension.lowercased() == "ofx", let inbox,
              url.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath() == inbox,
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink != true else { return }
        var error: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(
            writingItemAt: url, options: .forDeleting, error: &error
        ) { coordinatedURL in
            guard coordinatedURL.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath() == inbox else { return }
            try? FileManager.default.removeItem(at: coordinatedURL)
        }
    }

    static func removeAbandonedCopies() {
        guard let inbox,
              let files = try? FileManager.default.contentsOfDirectory(
                at: inbox, includingPropertiesForKeys: [.creationDateKey], options: [.skipsHiddenFiles]
              ) else { return }
        let cutoff = Date().addingTimeInterval(-86_400)
        for file in files {
            guard let created = try? file.resourceValues(forKeys: [.creationDateKey]).creationDate,
                  created < cutoff else { continue }
            removeCopy(at: file)
        }
    }
}
