import Foundation
import Observation

@MainActor
@Observable
final class OfxImportViewModel {
    nonisolated static let maximumFileSize = 65_536

    private let service: OfxImportService
    private let onFinancialChange: @MainActor () async -> Void

    private(set) var review: OfxImportReviewSession?
    private(set) var fileName = ""
    private(set) var decisions: [Int: OfxImportDecision] = [:]
    private(set) var operation: OfxImportOperation?
    private(set) var intent: OfxImportIntent?
    private(set) var receipt: OfxImportReceipt?
    private(set) var state: OfxImportState = .reviewing
    private(set) var errorMessage: String?
    private(set) var recoveryUnavailable = false
    private(set) var hasRecoveredOperation = false
    private(set) var isBusy = false
    private(set) var pendingCheckComplete = false

    init(service: OfxImportService, onFinancialChange: @escaping @MainActor () async -> Void = {}) {
        self.service = service
        self.onFinancialChange = onFinancialChange
    }

    var canStartImport: Bool {
        pendingCheckComplete && !isBusy && operation == nil && intent == nil && state == .reviewing
    }

    var canCloseReservation: Bool {
        guard !isBusy, intent?.status == .reserved else { return false }
        switch state {
        case .reserved, .outcomeUnresolved: return true
        default: return false
        }
    }

    private var canEditReview: Bool {
        pendingCheckComplete && !isBusy && operation == nil && intent == nil && state == .reviewing
    }

    var preview: OfxPreview? { review?.preview }

    var canReserve: Bool {
        guard canEditReview, let preview else { return false }
        let requiredRows = preview.items.compactMap { item -> Int? in
            switch item.status {
            case .eligible, .reviewRequired: item.row
            case .alreadyRegistered, .ineligible: nil
            }
        }
        guard requiredRows.allSatisfy({ decisions[$0] != nil }) else { return false }
        let linkedIDs = decisions.values.compactMap { decision in
            decision.action == .link ? decision.movementId : nil
        }
        return Set(linkedIDs).count == linkedIDs.count
    }

    var selectedCount: Int { decisions.values.filter { $0.action == .import }.count }
    var linkedCount: Int { decisions.values.filter { $0.action == .link }.count }
    var ignoredCount: Int {
        decisions.values.filter { $0.action == .ignore }.count
            + (preview?.items.filter { $0.status == .alreadyRegistered }.count ?? 0)
    }
    var ineligibleCount: Int {
        preview?.items.filter { $0.status == .ineligible }.count ?? 0
    }

    func decision(for row: Int) -> OfxImportDecision? { decisions[row] }

    func isCandidateLinkedElsewhere(_ candidateID: UUID, row: Int) -> Bool {
        decisions.values.contains { $0.row != row && $0.action == .link && $0.movementId == candidateID }
    }

    func choose(row: Int, action: OfxImportDecisionAction, movementID: UUID? = nil) {
        guard canEditReview, let item = preview?.items.first(where: { $0.row == row }),
              item.status == .eligible || item.status == .reviewRequired else { return }
        do {
            decisions[row] = try OfxImportDecision(row: row, action: action, movementId: movementID)
            errorMessage = nil
        } catch {
            errorMessage = String(localized: "Choose one valid decision for each statement row.")
        }
    }

    func clearError() { errorMessage = nil }

    func reportFilePickerFailure() {
        errorMessage = String(localized: "The file could not be opened. Choose another OFX file and try again.")
    }

    func importFile(at url: URL, accountID: UUID) async {
        guard canStartImport else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }

        do {
            let readTask = Task.detached(priority: .userInitiated) {
                try Self.readOFX(at: url)
            }
            let source = try await withTaskCancellationHandler {
                try await readTask.value
            } onCancel: {
                readTask.cancel()
            }
            let session = try await service.preview(accountId: accountID, ofx: source)
            review = session
            fileName = url.lastPathComponent
            hasRecoveredOperation = false
            recoveryUnavailable = false
            operation = nil
            intent = nil
            receipt = nil
            decisions = Dictionary(uniqueKeysWithValues: session.preview.items.compactMap { item in
                guard item.status == .eligible,
                      let decision = try? OfxImportDecision(row: item.row, action: .import) else { return nil }
                return (item.row, decision)
            })
            state = .reviewing
        } catch is CancellationError {
            return
        } catch let error as APIError {
            errorMessage = error.localizedDescription
        } catch FileReadError.unsupportedType {
            errorMessage = String(localized: "Choose an OFX file.")
        } catch FileReadError.tooLarge {
            errorMessage = String(localized: "This OFX file is too large to import.")
        } catch FileReadError.empty {
            errorMessage = String(localized: "The OFX file is empty.")
        } catch {
            errorMessage = String(localized: "The OFX file could not be read. Check that it is a supported OFX file.")
        }
    }

    func reserve() async {
        guard canReserve, let review, !isBusy else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }

        do {
            let operation = try await service.prepareImport(
                review: review,
                decisions: decisions.values.sorted { $0.row < $1.row }
            )
            self.operation = operation
            state = .reserving(idempotencyKey: operation.idempotencyKey)
            do {
                let reservation = try await service.reserve(operation)
                apply(reservation, for: operation)
                if reservation.status == .committed {
                    await resolveReceipt(for: operation)
                }
            } catch {
                state = OfxImportState.afterWriteFailure(
                    Self.apiError(from: error),
                    idempotencyKey: operation.idempotencyKey,
                    stage: .reservation
                )
                await reconcileReservation(operation)
            }
        } catch let error as APIError {
            errorMessage = error.localizedDescription
        } catch {
            errorMessage = String(localized: "Review the statement again before reserving the import.")
        }
    }

    func confirm() async {
        guard let operation, !isBusy, case .reserved(let key) = state,
              key == operation.idempotencyKey else { return }
        isBusy = true
        errorMessage = nil
        state = .confirming(idempotencyKey: operation.idempotencyKey)
        defer { isBusy = false }

        do {
            await apply(try await service.confirm(operation))
        } catch {
            let failureState = OfxImportState.afterWriteFailure(
                Self.apiError(from: error),
                idempotencyKey: operation.idempotencyKey,
                stage: .confirmation
            )
            do {
                if let receipt = try await service.lookupReceipt(for: operation) {
                    await apply(receipt)
                    return
                }
            } catch {
                // A missing or unavailable receipt does not prove that confirmation had no effect.
            }
            state = failureState
            errorMessage = Self.unresolvedMessage
        }
    }

    func cancelReservation() async {
        guard let intent, canCloseReservation else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        await close(intent)
    }

    func recoverPending() async -> Bool {
        guard !isBusy else { return true }
        // Never replace an operation or an unacknowledged result in memory.
        guard operation == nil, intent == nil, state == .reviewing else { return true }
        isBusy = true
        defer { isBusy = false }
        return await loadNextPending()
    }

    private func loadNextPending() async -> Bool {
        errorMessage = nil
        recoveryUnavailable = false
        pendingCheckComplete = false
        do {
            let pending = try await service.pendingIntents().sorted {
                if $0.reservedAt.date == $1.reservedAt.date {
                    return $0.idempotencyKey.uuidString < $1.idempotencyKey.uuidString
                }
                return $0.reservedAt.date < $1.reservedAt.date
            }
            guard let next = pending.first else {
                hasRecoveredOperation = false
                pendingCheckComplete = true
                state = .reviewing
                return false
            }
            intent = next
            hasRecoveredOperation = true
            await recover(next)
            return true
        } catch {
            recoveryUnavailable = true
            hasRecoveredOperation = true
            errorMessage = Self.recoveryMessage
            return true
        }
    }

    @discardableResult
    func retryRecovery() async -> Bool {
        guard !isBusy else { return hasRecoveredOperation || recoveryUnavailable }
        if operation != nil, case .outcomeUnresolved = state {
            await retryUnresolved()
            return true
        }
        if let intent {
            isBusy = true
            errorMessage = nil
            defer { isBusy = false }
            // Refresh the server status before interpreting an earlier reservation.
            do {
                let pending = try await service.pendingIntents()
                guard let current = pending.first(where: {
                    $0.idempotencyKey == intent.idempotencyKey && $0.accountId == intent.accountId
                        && $0.environmentID == intent.environmentID && $0.sessionGeneration == intent.sessionGeneration
                }) else {
                    errorMessage = Self.unresolvedMessage
                    return true
                }
                self.intent = current
                await recover(current)
            } catch {
                errorMessage = Self.unresolvedMessage
            }
            return true
        }
        return await recoverPending()
    }

    func retryUnresolved() async {
        guard case let .outcomeUnresolved(idempotencyKey, stage, _) = state,
              !isBusy else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }

        switch stage {
        case .reservation:
            guard let operation, operation.idempotencyKey == idempotencyKey else { return }
            do {
                let reservation = try await service.reserve(operation)
                apply(reservation, for: operation)
                if reservation.status == .committed { await resolveReceipt(for: operation) }
            } catch {
                state = OfxImportState.afterWriteFailure(
                    Self.apiError(from: error), idempotencyKey: idempotencyKey, stage: .reservation
                )
                await reconcileReservation(operation)
            }
        case .confirmation:
            guard let operation, operation.idempotencyKey == idempotencyKey else { return }
            do {
                await apply(try await service.confirm(operation))
            } catch {
                do {
                    if let receipt = try await service.lookupReceipt(for: operation) {
                        await apply(receipt)
                        return
                    }
                } catch {
                    // Keep the operation unresolved and retryable with its original key and body.
                }
                state = OfxImportState.afterWriteFailure(
                    Self.apiError(from: error), idempotencyKey: idempotencyKey, stage: .confirmation
                )
                errorMessage = Self.unresolvedMessage
            }
        case .receiptLookup:
            if let operation, operation.idempotencyKey == idempotencyKey {
                await resolveReceipt(for: operation)
            } else if let intent, intent.idempotencyKey == idempotencyKey {
                await recover(intent)
            }
        case .close:
            guard let intent, intent.idempotencyKey == idempotencyKey else { return }
            await close(intent)
        }
    }

    func acknowledgeAndFinish() async -> Bool {
        guard let intent, !isBusy else { return false }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }

        do {
            switch state {
            case let .committed(receipt):
                state = try await service.acknowledge(intent, after: receipt)
            case .closedNoEffect:
                state = try await service.acknowledge(intent)
            case .acknowledged:
                return true
            default:
                return false
            }
            clearSourceMaterial()
            self.intent = nil
            receipt = nil
            hasRecoveredOperation = false
            // Recheck the authoritative list after each acknowledgement. A failed
            // check keeps imports blocked and presents recovery again.
            state = .reviewing
            let morePending = await loadNextPending()
            return !morePending
        } catch {
            errorMessage = String(localized: "The result is known, but the pending operation could not be acknowledged. Try again.")
            return false
        }
    }

    func discardReview() {
        guard canEditReview else { return }
        review = nil
        fileName = ""
        decisions = [:]
        errorMessage = nil
        state = .reviewing
    }

    private func recover(_ intent: OfxImportIntent) async {
        do {
            switch intent.status {
            case .reserved:
                state = .reserved(idempotencyKey: intent.idempotencyKey)
                errorMessage = Self.unresolvedMessage
            case .committed:
                let recovered = try await service.recover(intent)
                if case .committed(let receipt) = recovered {
                    await apply(receipt)
                } else {
                    state = recovered
                    errorMessage = Self.unresolvedMessage
                }
            case .closedNoEffect:
                state = .closedNoEffect(idempotencyKey: intent.idempotencyKey)
            }
        } catch {
            state = .outcomeUnresolved(
                idempotencyKey: intent.idempotencyKey,
                stage: intent.status == .reserved ? .close : .receiptLookup,
                reason: Self.recoveryReason(from: error)
            )
            errorMessage = Self.unresolvedMessage
        }
    }

    private func close(_ intent: OfxImportIntent) async {
        do {
            let resolution = try await service.close(intent)
            switch resolution.status {
            case .reserved:
                state = OfxImportState.afterClose(resolution)
                errorMessage = Self.unresolvedMessage
            case .closedNoEffect:
                self.intent = Self.updated(intent, status: .closedNoEffect, terminalAt: resolution.terminalAt)
                state = .closedNoEffect(idempotencyKey: intent.idempotencyKey)
                clearSourceMaterial()
            case .committed:
                self.intent = Self.updated(intent, status: .committed, terminalAt: resolution.terminalAt)
                state = OfxImportState.afterClose(resolution)
                if case .committed(let receipt) = state {
                    await apply(receipt)
                } else {
                    errorMessage = Self.unresolvedMessage
                    clearSourceMaterial()
                }
            }
        } catch {
            state = OfxImportState.afterWriteFailure(
                Self.apiError(from: error), idempotencyKey: intent.idempotencyKey, stage: .close
            )
            errorMessage = Self.unresolvedMessage
        }
    }

    private func reconcileReservation(_ operation: OfxImportOperation) async {
        do {
            let pending = try await service.pendingIntents(for: operation)
            guard let found = pending.first(where: {
                $0.idempotencyKey == operation.idempotencyKey
                    && $0.accountId == operation.accountId
                    && $0.environmentID == operation.environmentID
                    && $0.sessionGeneration == operation.sessionGeneration
            }) else {
                errorMessage = Self.unresolvedMessage
                return
            }
            intent = found
            switch found.status {
            case .reserved:
                state = .reserved(idempotencyKey: found.idempotencyKey)
            case .closedNoEffect:
                state = .closedNoEffect(idempotencyKey: found.idempotencyKey)
                clearSourceMaterial()
            case .committed:
                await resolveReceipt(for: operation)
            }
        } catch {
            errorMessage = Self.unresolvedMessage
        }
    }

    private func resolveReceipt(for operation: OfxImportOperation) async {
        do {
            guard let found = try await service.lookupReceipt(for: operation) else {
                state = .outcomeUnresolved(
                    idempotencyKey: operation.idempotencyKey,
                    stage: .confirmation,
                    reason: .receiptUnavailable
                )
                errorMessage = Self.unresolvedMessage
                return
            }
            await apply(found)
        } catch {
            state = .outcomeUnresolved(
                idempotencyKey: operation.idempotencyKey,
                stage: .confirmation,
                reason: Self.recoveryReason(from: error)
            )
            errorMessage = Self.unresolvedMessage
        }
    }

    private func apply(_ reservation: OfxIntentReservation, for operation: OfxImportOperation) {
        let intent = OfxImportIntent(
            idempotencyKey: reservation.intentKey,
            accountId: operation.accountId,
            status: reservation.status,
            reservedAt: reservation.reservedAt,
            expiresAt: reservation.expiresAt,
            terminalAt: reservation.terminalAt,
            environmentID: operation.environmentID,
            sessionGeneration: operation.sessionGeneration
        )
        self.intent = intent
        state = OfxImportState.afterReservation(reservation)
    }

    private func apply(_ receipt: OfxImportReceipt) async {
        self.receipt = receipt
        state = .committed(receipt)
        errorMessage = nil
        if let intent {
            self.intent = Self.updated(intent, status: .committed, terminalAt: receipt.confirmedAt)
        } else if let operation {
            self.intent = OfxImportIntent(
                idempotencyKey: receipt.id,
                accountId: receipt.accountId,
                status: .committed,
                reservedAt: receipt.confirmedAt,
                expiresAt: receipt.confirmedAt,
                terminalAt: receipt.confirmedAt,
                environmentID: operation.environmentID,
                sessionGeneration: operation.sessionGeneration
            )
        }
        clearSourceMaterial()
        await onFinancialChange()
    }

    private func clearSourceMaterial() {
        review = nil
        fileName = ""
        decisions = [:]
        operation = nil
    }

    private static func updated(
        _ intent: OfxImportIntent, status: MvpIntentStatus, terminalAt: MvpTimestamp?
    ) -> OfxImportIntent {
        OfxImportIntent(
            idempotencyKey: intent.idempotencyKey,
            accountId: intent.accountId,
            status: status,
            reservedAt: intent.reservedAt,
            expiresAt: intent.expiresAt,
            terminalAt: terminalAt,
            environmentID: intent.environmentID,
            sessionGeneration: intent.sessionGeneration
        )
    }

    private static func apiError(from error: Error) -> APIError {
        (error as? APIError) ?? .invalidResponse
    }

    private static func recoveryReason(from error: Error) -> OfxImportRecoveryReason {
        switch error as? APIError {
        case .transport?: .transportFailure
        case .mvpConflict?, .idempotencyConflict?: .conflict
        default: .responseFailure
        }
    }

    private static var unresolvedMessage: String {
        String(localized: "The import result is still being checked. Do not start another import for this statement.")
    }

    private static var recoveryMessage: String {
        String(localized: "Pending imports could not be checked. Try again before starting another import.")
    }

    private enum FileReadError: Error {
        case unsupportedType
        case tooLarge
        case empty
        case unreadable
    }

    nonisolated private static func readOFX(at url: URL) throws -> String {
        try Task.checkCancellation()
        guard url.pathExtension.lowercased() == "ofx" else { throw FileReadError.unsupportedType }
        let hasScope = url.startAccessingSecurityScopedResource()
        defer { if hasScope { url.stopAccessingSecurityScopedResource() } }

        let data: Data
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            var buffer = Data()
            while buffer.count <= maximumFileSize {
                try Task.checkCancellation()
                let remaining = maximumFileSize + 1 - buffer.count
                guard let chunk = try handle.read(upToCount: min(8_192, remaining)), !chunk.isEmpty else { break }
                buffer.append(chunk)
            }
            data = buffer
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw FileReadError.unreadable
        }
        guard data.count <= maximumFileSize else { throw FileReadError.tooLarge }
        guard let decoded = String(data: data, encoding: .utf8) else { throw FileReadError.unreadable }
        let source = decoded.hasPrefix("\u{FEFF}") ? String(decoded.dropFirst()) : decoded
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw FileReadError.empty
        }
        return source
    }
}
