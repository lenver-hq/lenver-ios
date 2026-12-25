import Foundation
import Observation

/// Keeps incoming documents only for the current process and authenticated session.
@MainActor
@Observable
final class OfxDocumentInbox {
    enum ReceiptContext {
        case restoring(environmentID: String)
        case authenticated(OfxDocumentSession)
        case signedOut(environmentID: String)
    }

    private struct Entry {
        let document: OfxDocument
        let environmentID: String
        let session: OfxDocumentSession?
    }

    private let lifetime: TimeInterval
    private let now: () -> Date
    private let isActive: @MainActor (AuthenticationSession, Int) async -> Bool
    private let capacity = 5
    private var entries: [Entry] = []
    private var reads: [UUID: Task<Void, Never>] = [:]
    private var epoch = UUID()
    private(set) var errorMessage: String?

    init(
        lifetime: TimeInterval = 300, now: @escaping () -> Date = Date.init,
        isActive: (@MainActor (AuthenticationSession, Int) async -> Bool)? = nil
    ) {
        self.lifetime = lifetime
        self.now = now
        self.isActive = isActive ?? { session, generation in
            await session.hasActiveSession(generation: generation)
        }
    }

    var pendingIDs: [UUID] {
        entries.filter { !isExpired($0.document) }.map(\.document.id)
    }

    var automaticID: UUID? {
        guard let entry = entries.first(where: { !isExpired($0.document) }),
              entry.session != nil else { return nil }
        return entry.document.id
    }

    @discardableResult
    func receive(_ url: URL, context: ReceiptContext, session: AuthenticationSession) -> Task<Void, Never>? {
        guard url.isFileURL else { return nil }
        removeExpired()
        guard entries.count + reads.count < capacity else {
            Task.detached { OfxDeliveredFileCleanup.removeCopy(at: url) }
            errorMessage = String(localized: "Too many statements are waiting. Review or discard one first.")
            return nil
        }

        let id = UUID()
        let currentEpoch = epoch
        let receivedAt = now()
        let task = Task { [weak self] in
            defer { self?.reads[id] = nil }
            let read = Task.detached(priority: .userInitiated) {
                defer { OfxDeliveredFileCleanup.removeCopy(at: url) }
                return try OfxDocumentReader.read(at: url)
            }
            do {
                let source = try await withTaskCancellationHandler {
                    try await read.value
                } onCancel: {
                    read.cancel()
                }
                guard let self else { return }
                let environmentID: String
                let documentSession: OfxDocumentSession?
                switch context {
                case let .authenticated(scope):
                    guard await self.isActive(session, scope.generation) else { return }
                    environmentID = scope.environmentID
                    documentSession = scope
                case let .restoring(environment):
                    let generation = AuthenticationSession.initialGeneration
                    let restored = try? await session.restore()
                    guard await session.isCurrent(generation) else { return }
                    if restored == true {
                        guard await self.isActive(session, generation) else { return }
                        documentSession = OfxDocumentSession(generation: generation, environmentID: environment)
                    } else {
                        documentSession = nil
                    }
                    environmentID = environment
                case let .signedOut(environment):
                    environmentID = environment
                    documentSession = nil
                }
                // An await above can allow clear() to run. Check the epoch after it.
                guard self.epoch == currentEpoch, !Task.isCancelled else { return }
                let document = OfxDocument(id: id, name: url.lastPathComponent, source: source, receivedAt: receivedAt)
                guard !self.isExpired(document) else { return }
                self.entries.append(Entry(document: document, environmentID: environmentID, session: documentSession))
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(self?.lifetime ?? 300))
                    self?.removeExpired()
                }
            } catch is CancellationError {
                // A session change or cancellation discards the snapshot.
            } catch {
                guard let self, self.epoch == currentEpoch, !Task.isCancelled else { return }
                self.errorMessage = OfxImportMessages.previewFailure(error)
            }
        }
        reads[id] = task
        return task
    }

    func take(_ id: UUID, session: OfxDocumentSession, allowUnassigned: Bool = false) -> OfxReceivedDocument? {
        removeExpired()
        guard let index = entries.firstIndex(where: { $0.document.id == id }) else { return nil }
        let entry = entries[index]
        guard entry.session != nil || allowUnassigned else { return nil }
        entries.remove(at: index)
        guard entry.environmentID == session.environmentID,
              entry.session == nil || entry.session == session else { return nil }
        return OfxReceivedDocument(document: entry.document, session: session)
    }

    func discard(_ id: UUID) {
        entries.removeAll { $0.document.id == id }
    }

    func clear() {
        epoch = UUID()
        for read in reads.values { read.cancel() }
        reads.removeAll()
        entries.removeAll()
        errorMessage = nil
    }

    func clearError() { errorMessage = nil }

    private func isExpired(_ document: OfxDocument) -> Bool {
        now().timeIntervalSince(document.receivedAt) >= lifetime
    }

    private func removeExpired() {
        entries.removeAll { isExpired($0.document) }
    }
}
