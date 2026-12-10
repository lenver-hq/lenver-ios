import Foundation
import Observation

@MainActor
@Observable
final class MvpAccountViewModel {
    enum HistoryType: String, CaseIterable, Sendable, Hashable {
        case all, income, expense
    }

    enum State {
        case loading
        case loaded(MvpAccountSummary)
        case unavailable
        case failed
    }

    private let service: MvpAccountService
    private let session: AuthenticationSession
    private let store: MvpIntentStore
    private let auditIdentity: () -> (method: String?, appleAvailable: Bool)
    var auditAuthMethod: String? { auditIdentity().method }
    var auditAppleAvailable: Bool { auditIdentity().appleAvailable }
    private let canSend: @MainActor @Sendable () -> Bool
    private var generation: Int?
    private var principalID: UUID?
    private var selectedAccountID: UUID?
    private var pending: MvpIntent?
    private(set) var pendingStatus: MvpIntentStatus?
    private var confirmedIntent: MvpIntent?
    var hasUnacknowledgedReceipt: Bool { confirmedIntent != nil }
    var unacknowledgedReceiptID: UUID? {
        switch confirmedIntent?.operation {
        case .opening: confirmedIntent?.accountID == nil ? nil : confirmedIntent?.key
        case .check: checkReceipt?.id
        case .recovery: recoveryReceipt?.id
        case .audit: auditReceipt?.id
        default: nil
        }
    }
    private var storageReady = false
    private var appliedHistoryKey: String?
    private var historyInFlightKey: String?
    private var historyRequestID = UUID()
    private(set) var state: State = .loading
    private(set) var preview: MvpOpening?
    private(set) var checkPreview: MvpCheckPreview?
    private(set) var recoveryReceipt: MvpRecoveryReceipt?
    private(set) var auditReceipt: MvpAuditReceipt?
    private(set) var auditRefreshID: UUID?
    private(set) var checkReceipt: MvpCheckReceipt?
    private(set) var entries: [MvpHistoryEntry] = []
    private(set) var recentEntries: [MvpHistoryEntry] = []
    private(set) var recentHistoryAvailable = false
    private(set) var nextCursor: String?
    private(set) var historyLoading = false
    private(set) var historyMessage: String?
    private(set) var refreshFailed = false
    var historySearch = ""
    var historyType: HistoryType = .all
    var historyStartDate: Date?
    var historyEndDate: Date?
    private(set) var confirmedID: UUID?
    private(set) var busy = false
    private(set) var message: String?
    var transactionForm: CreateTransactionViewModel?

    var hasPendingOpening: Bool { pending?.operation == .opening }
    func isCurrentPrincipal(_ id: UUID) -> Bool { principalID == id }
    var hasPendingTransaction: Bool { pending?.operation == .transaction }
    var hasPendingRecovery: Bool { pending?.operation == .recovery }
    var hasPendingAudit: Bool { pending?.operation == .audit }
    var hasPendingContextualAudit: Bool {
        guard let pending, pending.operation == .audit,
              let input = try? JSONDecoder().decode(MvpAuditInput.self, from: pending.body) else { return false }
        return input.action.needsContextualProof
    }
    var pendingAuditAction: MvpAuditInput.Action? {
        guard let pending, pending.operation == .audit,
              let input = try? JSONDecoder().decode(MvpAuditInput.self, from: pending.body) else { return nil }
        return input.action
    }
    var hasPendingBaseChange: Bool {
        guard let pending, pending.operation == .audit,
              let input = try? JSONDecoder().decode(MvpAuditInput.self, from: pending.body) else { return false }
        return input.action.concernsBase
    }
    var hasPendingCheck: Bool { pending?.operation == .check }
    var canWrite: Bool {
        guard case .loaded = state else { return false }
        return storageReady && pending == nil && !busy
    }
    var historyFilterKey: String {
        [historySearch, historyType.rawValue,
         historyStartDate.map { String($0.timeIntervalSince1970) } ?? "",
         historyEndDate.map { String($0.timeIntervalSince1970) } ?? ""].joined(separator: "|")
    }

    init(
        service: MvpAccountService,
        session: AuthenticationSession,
        store: MvpIntentStore = MvpIntentStore(),
        auditIdentity: @escaping () -> (method: String?, appleAvailable: Bool) = { (nil, false) },
        canSend: @escaping @MainActor @Sendable () -> Bool = { true }
    ) {
        self.service = service
        self.session = session
        self.store = store
        self.canSend = canSend
        self.auditIdentity = auditIdentity
    }

    func load(
        accountID: UUID? = nil, recover: Bool = false, keepSelection: Bool = false, foreground: Bool = false
    ) async {
        guard !busy, !Task.isCancelled else { return }
        busy = true
        defer { busy = false }
        if !keepSelection {
            selectedAccountID = accountID
            if case let .loaded(summary) = state, summary.account?.id != accountID {
                discardSnapshot(to: .loading)
            }
        }
        if pending == nil && confirmedIntent == nil { message = nil }
        let expected = await session.currentGeneration()
        if generation == nil { generation = expected }
        guard generation == expected else {
            storageReady = false
            discardSnapshot(to: .failed)
            return
        }

        guard let summary = await read(generation: expected, foreground: foreground) else { return }
        do {
            try await checkSession(expected)
            let saved = try await store.load(environment: service.environmentID, principalID: summary.principalId)
            try await checkSession(expected)
            storageReady = true
            pending = saved == confirmedIntent ? nil : saved
            pendingStatus = nil
            if saved == nil, confirmedIntent == nil {
                do {
                    let remote = try await service.pendingIntents(generation: expected)
                    try await checkSession(expected)
                    if let recovered = remote.first {
                        let restored = try recovered.restore(
                            environment: service.environmentID, principalID: summary.principalId
                        )
                        try await store.save(restored)
                        try await checkSession(expected)
                        pending = restored
                        pendingStatus = recovered.status
                    }
                } catch is CancellationError {
                    storageReady = false
                    if !Task.isCancelled { discardSnapshot(to: .failed) }
                    return
                } catch {
                    storageReady = false
                    message = Self.pendingRecoveryMessage
                }
            }
        } catch is CancellationError {
            storageReady = false
            if !Task.isCancelled { discardSnapshot(to: .failed) }
            return
        } catch MvpIntentStore.StorageError.missingProtectedIntent {
            storageReady = false
            message = String(localized: "O envio protegido está indisponível. Novos envios estão bloqueados.")
        } catch {
            storageReady = false
            message = String(localized: "Armazenamento protegido indisponível. Tente consultar novamente antes de enviar.")
        }

        if recover, storageReady, let pending {
            if hasPendingContextualAudit {
                message = Self.pendingRecoveryMessage
            } else if pendingStatus == .closedNoEffect {
                message = String(localized: "Este envio foi encerrado sem efeito. Confirme para liberar o armazenamento local.")
            } else {
                await resolve(pending, generation: expected, lookup: true)
            }
        }
    }

    func loadMore() async {
        guard !historyLoading, let generation, let nextCursor,
              case let .loaded(summary) = state, let accountID = summary.account?.id else { return }
        let zone = summary.base.flatMap { TimeZone(identifier: $0.referenceZone) } ?? .current
        let key = historyFilterKey + "|\(zone.identifier)"
        guard key == appliedHistoryKey else { return }
        let requestID = historyRequestID
        historyLoading = true
        defer { if requestID == historyRequestID { historyLoading = false } }
        do {
            let page = try await service.history(
                accountID: accountID, cursor: nextCursor,
                filters: historyFilters(in: zone, includeDates: summary.base != nil), generation: generation
            )
            try await identify(page.summary, generation: generation)
            guard requestID == historyRequestID,
                  key == historyFilterKey + "|\(zone.identifier)",
                  page.summary.account?.id == accountID,
                  page.summary.revision == summary.revision else { return }
            entries += page.entries
            self.nextCursor = page.nextCursor
            historyMessage = nil
        } catch APIError.mvpConflict(code: "STALE_REVISION") {
            guard requestID == historyRequestID else { return }
            appliedHistoryKey = nil
            self.nextCursor = nil
            historyMessage = "O histórico mudou. Atualize as movimentações para continuar."
        } catch is CancellationError {
            return
        } catch {
            guard requestID == historyRequestID else { return }
            historyMessage = "Não foi possível carregar mais movimentações. Tente novamente."
        }
    }

    func applyHistoryFilters(in zone: TimeZone) async {
        guard let generation, case let .loaded(summary) = state,
              let accountID = summary.account?.id else { return }
        let filters = historyFilters(in: zone, includeDates: summary.base != nil)
        let key = historyFilterKey + "|\(zone.identifier)"
        guard key != appliedHistoryKey, key != historyInFlightKey else { return }
        let requestID = UUID()
        historyRequestID = requestID
        historyLoading = true
        historyInFlightKey = key
        entries = []
        nextCursor = nil
        historyMessage = nil
        defer { finishHistoryRequest(requestID) }
        do {
            let page = try await service.history(accountID: accountID, filters: filters, generation: generation)
            try await identify(page.summary, generation: generation)
            guard requestID == historyRequestID, key == historyFilterKey + "|\(zone.identifier)",
                  page.summary.account?.id == accountID else { return }
            if filters.search == nil && filters.startDate == nil && filters.endDate == nil && filters.type == nil {
                recentEntries = Array(page.entries.prefix(3))
                recentHistoryAvailable = true
            } else if page.summary.revision != summary.revision {
                recentEntries = []
                recentHistoryAvailable = false
            }
            state = .loaded(page.summary)
            entries = page.entries
            nextCursor = page.nextCursor
            appliedHistoryKey = key
        } catch is CancellationError {
            return
        } catch {
            guard requestID == historyRequestID else { return }
            historyMessage = "Não foi possível consultar as movimentações. Tente novamente."
        }
    }

    func clearHistoryFilters() {
        historySearch = ""
        historyType = .all
        historyStartDate = nil
        historyEndDate = nil
    }

    private func historyFilters(in zone: TimeZone, includeDates: Bool = true) -> MvpHistoryFilters {
        let search = historySearch.trimmingCharacters(in: .whitespacesAndNewlines)
        return MvpHistoryFilters(
            search: search.isEmpty ? nil : search,
            startDate: includeDates ? historyStartDate.map { Self.civilDay($0, in: zone) } : nil,
            endDate: includeDates ? historyEndDate.map { Self.civilDay($0, in: zone) } : nil,
            type: historyType == .all ? nil : historyType.rawValue
        )
    }

    private static func civilDay(_ date: Date, in zone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    func review(amount: String, start: Date, zone: TimeZone, accountID: UUID? = nil) async {
        guard let generation, principalID != nil, canWrite else { return }
        if let accountID {
            guard case let .loaded(summary) = state, summary.account?.id == accountID,
                  summary.legacyAdoptionAvailable == true else { return }
        }
        guard let baseMinor = Self.parseMinor(amount) else {
            message = String(localized: "Informe um valor em reais com até duas casas decimais.")
            return
        }
        busy = true
        defer { busy = false }
        message = nil
        do {
            let opening = MvpOpening(
                baseMinor: String(baseMinor), coverageStart: start, referenceZone: zone.identifier, accountId: accountID
            )
            let result = try await service.preview(opening, generation: generation)
            try await checkSession(generation)
            guard result.accountId == accountID else { throw APIError.invalidResponse }
            preview = result
        } catch is CancellationError {
            return
        } catch {
            message = String(localized: "Não foi possível revisar a base. Confira o valor e a data de início ou tente novamente.")
        }
    }

    func edit() {
        guard canWrite else { return }
        preview = nil
        message = nil
    }

    func confirm() async {
        guard let generation, let principalID, !busy else { return }
        if let pending, pending.operation == .opening {
            await consultPendingOutcome()
            return
        }
        guard let preview, canWrite else { return }
        busy = true
        defer { busy = false }
        do {
            let intent = MvpIntent(
                environment: service.environmentID, principalID: principalID, accountID: preview.accountId,
                operation: .opening, key: UUID(), body: try APIClient.freeze(preview)
            )
            try await persist(intent, generation: generation)
            await resolve(intent, generation: generation)
        } catch is CancellationError {
            return
        } catch {
            message = String(localized: "Não foi possível proteger a abertura no dispositivo. Nenhum envio foi iniciado.")
        }
    }

    func editCheck() {
        guard canWrite else { return }
        checkPreview = nil
        checkReceipt = nil
        message = nil
    }

    func reviewCheck(amount: String, reference: Date) async {
        guard canWrite, let generation else { return }
        guard let observedMinor = Self.parseMinor(amount) else {
            message = String(localized: "Informe um valor em reais com até duas casas decimais.")
            return
        }
        busy = true
        defer { busy = false }
        message = nil
        do {
            switch state {
            case .loaded: break
            case .loading, .unavailable, .failed: _ = await read(generation: generation)
            }
            guard case let .loaded(summary) = state, summary.status == .available,
                  let accountID = summary.account?.id else {
                message = String(localized: "Não foi possível consultar a conta. Seus dados continuam no formulário. Tente novamente.")
                return
            }
            let input = MvpCheckInput(accountId: accountID, observedMinor: String(observedMinor), referenceAt: reference)
            let result = try await service.previewCheck(input, generation: generation)
            try await checkSession(generation)
            guard result.accountId == accountID else { throw APIError.invalidResponse }
            checkPreview = result
        } catch is CancellationError {
            return
        } catch APIError.mvpConflict(code: "OCCURRENCE_TIME_REQUIRED") {
            message = String(localized: "Um lançamento informado só por dia torna esse horário ambíguo. Escolha outro corte.")
        } catch APIError.badRequest {
            message = String(localized: "Escolha uma data e hora entre o início da cobertura e agora.")
        } catch {
            message = String(localized: "Não foi possível consultar a conferência. Seus dados continuam no formulário. Tente novamente.")
        }
    }

    func confirmCheck() async {
        guard canWrite, let generation, let principalID, let checkPreview else { return }
        busy = true
        defer { busy = false }
        do {
            let intent = MvpIntent(
                environment: service.environmentID, principalID: principalID, accountID: checkPreview.accountId,
                operation: .check, key: UUID(), body: try APIClient.freeze(MvpCheckConfirmation(preview: checkPreview))
            )
            try await persist(intent, generation: generation)
            await resolve(intent, generation: generation)
        } catch is CancellationError {
            return
        } catch {
            message = String(localized: "Não foi possível proteger a conferência no dispositivo. Nenhum envio foi iniciado.")
        }
    }

    func loadChecks(accountID: UUID, pendingOnly: Bool, after: UUID? = nil, revision: String? = nil) async throws -> MvpChecksPage {
        guard let generation else { throw CancellationError() }
        let page = try await service.checks(
            accountID: accountID, pendingOnly: pendingOnly, after: after, revision: revision, generation: generation
        )
        try await identify(page.summary, generation: generation)
        guard page.summary.account?.id == accountID else { throw APIError.invalidResponse }
        return page
    }

    func loadCheck(accountID: UUID, checkID: UUID, revision: String) async throws -> MvpCheckRecord {
        guard let generation else { throw CancellationError() }
        let record = try await service.check(accountID: accountID, checkID: checkID,
                                             revision: revision, generation: generation)
        try await identify(record.summary, generation: generation)
        guard record.summary.account?.id == accountID, record.summary.revision == revision,
              record.entry.id == checkID else { throw APIError.invalidResponse }
        return record
    }

    func previewRecovery(_ request: MvpRecoveryPreviewRequest) async throws -> MvpRecoveryPreview {
        guard let generation else { throw CancellationError() }
        let preview = try await service.previewRecovery(request, generation: generation)
        try await checkSession(generation)
        guard preview.accountId == request.input.accountId, preview.checkId == request.input.checkId else {
            throw APIError.invalidResponse
        }
        return preview
    }

    func loadAttributions(accountID: UUID, checkID: UUID) async throws -> [MvpAttributionRecord] {
        guard let generation else { throw CancellationError() }
        let records = try await service.attributions(accountID: accountID, checkID: checkID, generation: generation)
        try await checkSession(generation)
        return records
    }

    func loadRecoveryHistory(accountID: UUID, cursor: String?, revision: String) async throws -> MvpHistoryPage {
        guard let generation else { throw CancellationError() }
        let page = try await service.history(accountID: accountID, cursor: cursor, generation: generation)
        try await identify(page.summary, generation: generation)
        guard page.summary.account?.id == accountID else { throw APIError.invalidResponse }
        guard page.summary.revision == revision else { throw APIError.mvpConflict(code: "STALE_REVISION") }
        return page
    }

    func confirmRecovery(_ confirmation: MvpRecoveryConfirmation) async {
        guard canWrite, let generation, let principalID else { return }
        busy = true
        recoveryReceipt = nil
        defer { busy = false }
        do {
            let intent = MvpIntent(
                environment: service.environmentID, principalID: principalID, accountID: confirmation.input.accountId,
                operation: .recovery, key: UUID(), body: try APIClient.freeze(confirmation)
            )
            try await persist(intent, generation: generation)
            await resolve(intent, generation: generation)
        } catch is CancellationError {
            return
        } catch {
            message = String(localized: "Não foi possível proteger a recuperação no dispositivo. Nenhum envio foi iniciado.")
        }
    }

    func refreshAfterRecovery() async {
        guard let generation else { return }
        _ = await read(generation: generation, keepingContext: true)
    }

    func previewAudit(_ input: MvpAuditInput) async throws -> MvpAuditPreview {
        guard let generation else { throw CancellationError() }
        let preview = try await service.previewAudit(input, generation: generation)
        try await checkSession(generation)
        guard preview.accountId == input.accountId, preview.targetId == input.targetId else {
            throw APIError.invalidResponse
        }
        return preview
    }

    func loadBaseVersions(accountID: UUID) async throws -> [MvpBaseVersion] {
        guard let generation else { throw CancellationError() }
        let versions = try await service.baseVersions(accountID: accountID, generation: generation)
        try await checkSession(generation)
        guard versions.allSatisfy({ $0.accountId == accountID && $0.authorId == principalID }) else {
            throw APIError.invalidResponse
        }
        return versions
    }

    func loadMovementVersions(accountID: UUID, movementID: UUID) async throws -> [MvpMovementVersion] {
        guard let generation else { throw CancellationError() }
        let versions = try await service.movementVersions(accountID: accountID, movementID: movementID, generation: generation)
        try await checkSession(generation)
        return versions
    }

    func confirmAudit(_ confirmation: MvpAuditConfirmation, credential: MvpAuditCredential? = nil) async -> Bool {
        guard canWrite, confirmation.preview.previewToken != nil,
              !confirmation.input.action.needsContextualProof || credential != nil,
              let generation, let principalID else { return false }
        busy = true
        let previousReceiptID = auditReceipt?.id
        defer { busy = false }
        do {
            let intent = MvpIntent(
                environment: service.environmentID, principalID: principalID, accountID: confirmation.input.accountId,
                operation: .audit, key: UUID(), body: try APIClient.freeze(confirmation)
            )
            try await persist(intent, generation: generation)
            var proofID: UUID?
            if confirmation.input.action.needsContextualProof, let credential {
                do {
                    proofID = try await service.issueAuditProof(
                        MvpAuditAuthorizationRequest(confirmation: confirmation, credential: credential),
                        key: intent.key, generation: generation, canSend: canSend
                    )
                    try await checkSession(generation)
                } catch {
                    do {
                        try await finish(intent, generation: generation)
                        message = String(localized: "Não foi possível verificar sua identidade. Nenhuma alteração foi enviada nesta tentativa.")
                    } catch {
                        message = Self.pendingRecoveryMessage
                    }
                    return false
                }
            }
            await resolve(intent, generation: generation, proofID: proofID)
            return auditReceipt?.id != nil && auditReceipt?.id != previousReceiptID
        } catch is CancellationError {
            return false
        } catch {
            message = String(localized: "Não foi possível proteger a alteração no dispositivo. Nenhum envio foi iniciado.")
            return false
        }
    }

    func finishAttributionReview(_ receipt: MvpAuditReceipt) async {
        guard let generation, receipt.id == auditReceipt?.id, receipt.id != auditRefreshID else { return }
        auditRefreshID = receipt.id
        _ = await read(generation: generation, keepingContext: true)
    }

    func startTransaction() {
        guard canWrite, case let .loaded(summary) = state, summary.status == .available,
              let accountID = summary.account?.id, let revision = summary.revision, let base = summary.base else { return }
        confirmedID = nil
        checkReceipt = nil
        transactionForm = CreateTransactionViewModel(
            service: MvpFormSubmission { [weak self] request, key in
                guard let self else { throw CancellationError() }
                return try await self.register(request, key: key, revision: revision)
            },
            disposableDemoAccountID: accountID,
            occurrence: max(.now, base.coverageStart.date)
        )
    }

    func consultPendingOutcome() async {
        guard let generation, let pending, storageReady, !busy else { return }
        busy = true
        defer { busy = false }
        await resolve(pending, generation: generation, lookup: true)
    }

    func resubmitPendingIntent() async {
        guard let generation, let pending, storageReady, !busy,
              !hasPendingContextualAudit, pendingStatus != .closedNoEffect else { return }
        busy = true
        defer { busy = false }
        await resolve(pending, generation: generation)
    }

    func closePendingIntentWithoutEffect() async {
        guard let generation, let intent = pending, storageReady, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            _ = try await service.reserve(intent, generation: generation, canSend: canSend)
            let outcome = try await service.close(intent, generation: generation, canSend: canSend)
            try await checkSession(generation)
            if outcome.status == .committed {
                await resolve(intent, generation: generation, lookup: true)
                return
            }
            guard outcome.status == .closedNoEffect else { throw APIError.invalidResponse }
            try await service.acknowledge(intent, generation: generation, canSend: canSend)
            try await checkSession(generation)
            try await store.remove(intent)
            try await checkSession(generation)
            pending = nil
            pendingStatus = nil
            preview = nil
            checkPreview = nil
            message = String(localized: "Envio encerrado sem efeito. Revise os dados antes de criar outra intenção.")
        } catch is CancellationError {
            return
        } catch {
            message = Self.pendingRecoveryMessage
        }
    }

    func resubmitPendingAudit(credential: MvpAuditCredential) async -> Bool {
        guard let generation, let intent = pending, intent.operation == .audit,
              hasPendingContextualAudit, storageReady, !busy,
              pendingStatus != .closedNoEffect else { return false }
        busy = true
        defer { busy = false }
        do {
            let terms = try JSONDecoder().decode(MvpAuditIntentTerms.self, from: intent.body)
            guard let token = terms.previewToken else { throw APIError.invalidResponse }
            let request = MvpAuditResumeAuthorizationRequest(
                confirmation: MvpAuditResumeConfirmation(
                    input: terms.input, expectedRevision: terms.expectedRevision, previewToken: token
                ),
                credential: credential
            )
            let proofID = try await service.issueAuditProof(
                request, key: intent.key, generation: generation, canSend: canSend
            )
            try await checkSession(generation)
            await resolve(intent, generation: generation, proofID: proofID)
            return confirmedIntent?.key == intent.key
        } catch is CancellationError {
            return false
        } catch {
            message = Self.pendingRecoveryMessage
            return false
        }
    }

    func acknowledgeReceipt() async {
        guard let generation, let intent = confirmedIntent, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            try await discardAcknowledgedReceipt(intent, generation: generation)
        } catch is CancellationError {
            return
        } catch {
            message = String(localized: "Não foi possível concluir a gravação local. Tente recuperar o envio.")
        }
    }

    private func register(_ request: TransactionRequest, key: UUID, revision: String) async throws -> TransactionResponse {
        guard let generation, let principalID, canWrite,
              case let .loaded(summary) = state, summary.account?.id == request.accountId,
              revision == summary.revision else { throw CancellationError() }
        busy = true
        defer { busy = false }

        do {
            let body = try APIClient.freeze(MvpTransactionPayload(request: request, expectedRevision: revision))
            let intent = MvpIntent(
                environment: service.environmentID, principalID: principalID, accountID: request.accountId,
                operation: .transaction, key: key, body: body
            )
            try await persist(intent, generation: generation)
            guard let transaction = await resolve(intent, generation: generation) else {
                transactionForm = nil
                throw CancellationError()
            }
            return transaction
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw CreateTransactionDisplayError.requestRejected(
                message: String(localized: "Não foi possível proteger o lançamento no dispositivo. Nenhum envio foi iniciado.")
            )
        }
    }

    private func read(
        generation: Int, keepingContext: Bool = false, foreground: Bool = false
    ) async -> MvpAccountSummary? {
        let previousSnapshot: MvpAccountSummary?
        if case let .loaded(snapshot) = state {
            previousSnapshot = snapshot
        } else {
            previousSnapshot = nil
        }
        if !keepingContext, previousSnapshot == nil {
            discardSnapshot(to: .loading)
        }
        var summary: MvpAccountSummary
        do {
            summary = try await service.read(generation: generation, accountID: selectedAccountID)
            try await identify(summary, generation: generation)
        } catch is CancellationError {
            if !Task.isCancelled { discardSnapshot(to: .failed) }
            return nil
        } catch APIError.transport {
            preserveSnapshotAfterRefreshFailure()
            return nil
        } catch APIError.server, APIError.refreshUnavailable {
            preserveSnapshotAfterRefreshFailure()
            return nil
        } catch {
            storageReady = false
            discardSnapshot(to: .failed)
            return nil
        }

        refreshFailed = false
        // A concurrent filter response may already have published a newer summary.
        if case let .loaded(current) = state,
           current.principalId == summary.principalId, current.account?.id == summary.account?.id,
           let visibleRevision = current.revision.flatMap(Int64.init),
           let receivedRevision = summary.revision.flatMap(Int64.init),
           visibleRevision > receivedRevision {
            return current
        }
        let sameScope = previousSnapshot?.principalId == summary.principalId &&
            previousSnapshot?.account?.id == summary.account?.id
        let sameRevision = sameScope && previousSnapshot?.revision == summary.revision
        state = .loaded(summary)
        if !sameRevision {
            historyRequestID = UUID()
            appliedHistoryKey = nil
            historyLoading = false
            historyInFlightKey = nil
            entries = []
            nextCursor = nil
            recentEntries = []
            recentHistoryAvailable = summary.account == nil
        }

        guard let accountID = summary.account?.id else {
            return summary
        }

        let zone = summary.base.flatMap { TimeZone(identifier: $0.referenceZone) } ?? .current
        let filterKey = historyFilterKey
        let filters = historyFilters(in: zone, includeDates: summary.base != nil)
        let historyKey = filterKey + "|\(zone.identifier)"
        if foreground, sameRevision, historyMessage == nil, appliedHistoryKey == historyKey {
            return summary
        }
        let requestID = UUID()
        historyRequestID = requestID
        historyLoading = true
        historyInFlightKey = historyKey
        historyMessage = nil
        defer { finishHistoryRequest(requestID) }
        let hasFilters = filters.search != nil || filters.startDate != nil ||
            filters.endDate != nil || filters.type != nil

        do {
            var recentPage: MvpHistoryPage?
            if hasFilters {
                recentPage = try await service.history(
                    accountID: accountID, filters: MvpHistoryFilters(), generation: generation
                )
                if let recentPage {
                    try await identify(recentPage.summary, generation: generation)
                    guard historyRequestID == requestID, filterKey == historyFilterKey else { return summary }
                }
            }
            let page = try await service.history(
                accountID: accountID, filters: filters, generation: generation
            )
            try await identify(page.summary, generation: generation)
            guard page.summary.account?.id == accountID else { throw APIError.invalidResponse }
            guard historyRequestID == requestID, filterKey == historyFilterKey else { return summary }

            summary = page.summary
            entries = page.entries
            nextCursor = page.nextCursor
            recentEntries = []
            recentHistoryAvailable = false
            if let recentPage,
               recentPage.summary.account?.id == page.summary.account?.id,
               recentPage.summary.revision == page.summary.revision {
                recentEntries = Array(recentPage.entries.prefix(3))
                recentHistoryAvailable = true
            } else if !hasFilters {
                recentEntries = Array(page.entries.prefix(3))
                recentHistoryAvailable = true
            }
            appliedHistoryKey = historyKey
            state = .loaded(summary)
            return summary
        } catch is CancellationError {
            if !Task.isCancelled, historyRequestID == requestID {
                discardSnapshot(to: .failed)
            }
            return nil
        } catch {
            guard historyRequestID == requestID, filterKey == historyFilterKey else { return summary }
            nextCursor = nil
            historyMessage = "Não foi possível consultar as movimentações. Tente atualizar."
            appliedHistoryKey = nil
            return summary
        }
    }

    private func preserveSnapshotAfterRefreshFailure() {
        storageReady = false
        if case .loaded = state {
            refreshFailed = true
        } else {
            discardSnapshot(to: .unavailable)
        }
    }

    private func finishHistoryRequest(_ requestID: UUID) {
        guard historyRequestID == requestID else { return }
        historyLoading = false
        historyInFlightKey = nil
    }

    private func discardSnapshot(to nextState: State) {
        state = nextState
        entries = []
        nextCursor = nil
        recentEntries = []
        recentHistoryAvailable = false
        historyRequestID = UUID()
        historyLoading = false
        historyInFlightKey = nil
        historyMessage = nil
        appliedHistoryKey = nil
        refreshFailed = false
    }

    private func persist(_ intent: MvpIntent, generation: Int) async throws {
        try await checkSession(generation)
        guard canSend() else { throw CancellationError() }
        if let confirmedIntent {
            try await discardAcknowledgedReceipt(confirmedIntent, generation: generation)
        }
        try await store.save(intent)
        try await checkSession(generation)
        pending = intent
        pendingStatus = nil
    }

    private func discardAcknowledgedReceipt(_ intent: MvpIntent, generation: Int) async throws {
        try await checkSession(generation)
        do {
            try await service.acknowledge(intent, generation: generation, canSend: canSend)
        } catch APIError.http(statusCode: 404, message: _) {
            // Receipts committed before durable reservations can be adopted at acknowledgement.
            guard try await service.reserve(intent, generation: generation, canSend: canSend) == .committed else {
                throw APIError.invalidResponse
            }
            try await service.acknowledge(intent, generation: generation, canSend: canSend)
        }
        try await checkSession(generation)
        try await store.remove(intent)
        try await checkSession(generation)
        confirmedIntent = nil
    }

    @discardableResult
    private func resolve(
        _ intent: MvpIntent, generation: Int, proofID: UUID? = nil, lookup: Bool = false
    ) async -> TransactionResponse? {
        var isAttribution = false
        var isContextualAudit = false
        do {
            try await checkSession(generation)
            guard canSend(), storageReady, intent.principalID == principalID,
                  intent.environment == service.environmentID else { return nil }
            message = nil

            if !lookup && intent.operation != .opening {
                guard let target = intent.accountID, case let .loaded(summary) = state,
                      summary.status == .available || summary.baseSuspended == true,
                      summary.account?.id == target else {
                message = String(localized: "O envio pendente aguarda a consulta da conta vinculada.")
                    return nil
                }
            }

            let transaction: TransactionResponse?
            let check: MvpCheckReceipt?
            var recovery: MvpRecoveryReceipt?
            var audit: MvpAuditReceipt?
            let confirmation: String
            switch intent.operation {
            case .opening:
                let summary: MvpAccountSummary = try await outcome(intent, generation: generation, lookup: lookup)
                try await identify(summary, generation: generation)
                if let accountID = intent.accountID {
                    guard summary.account?.id == accountID, summary.base != nil,
                          summary.revision == "1" else { throw APIError.invalidResponse }
                }
                transaction = nil
                check = nil
                confirmation = String(localized: "Conta confirmada.")
            case .transaction:
                let receipt: MvpTransactionReceipt = try await outcome(intent, generation: generation, lookup: lookup)
                guard receipt.accountId == intent.accountID, let value = receipt.transaction else { throw APIError.invalidResponse }
                transaction = value
                check = nil
                confirmation = String(localized: "Lançamento confirmado.")
            case .legacyTransaction:
                let value: TransactionResponse = try await outcome(intent, generation: generation, lookup: lookup)
                guard value.accountId == intent.accountID else { throw APIError.invalidResponse }
                transaction = value
                check = nil
                confirmation = String(localized: "Lançamento confirmado.")
            case .check:
                let receipt: MvpCheckReceipt = try await outcome(intent, generation: generation, lookup: lookup)
                guard receipt.accountId == intent.accountID else { throw APIError.invalidResponse }
                transaction = nil
                check = receipt
                confirmation = String(localized: "Conferência confirmada. Você já pode registrar um lançamento.")
            case .recovery:
                let receipt: MvpRecoveryReceipt = try await outcome(intent, generation: generation, lookup: lookup)
                let target = try JSONDecoder().decode(MvpRecoveryTarget.self, from: intent.body)
                guard receipt.accountId == intent.accountID, receipt.authorId == intent.principalID,
                      receipt.checkId == target.checkId,
                      target.transactionId.map({ $0 == receipt.transactionId }) ?? true else {
                    throw APIError.invalidResponse
                }
                transaction = nil
                check = nil
                recovery = receipt
                confirmation = String(localized: "Recuperação confirmada. A conferência foi atualizada.")
            case .audit:
                let terms = try JSONDecoder().decode(MvpAuditIntentTerms.self, from: intent.body)
                isAttribution = terms.input.action.concernsAttribution
                isContextualAudit = terms.input.action.needsContextualProof
                let receipt: MvpAuditReceipt = try await outcome(
                    intent, generation: generation, lookup: lookup, proofID: proofID
                )
                guard receipt.accountId == intent.accountID, receipt.authorId == intent.principalID,
                      receipt.matches(terms.input, expectedRevision: terms.expectedRevision) else {
                    throw APIError.invalidResponse
                }
                transaction = nil
                check = nil
                audit = receipt
                confirmation = String(localized: "Alteração confirmada e registrada no histórico.")
            }

            try await checkSession(generation)
            // Keep the original lookup handle through process loss until the user acknowledges the outcome.
            confirmedIntent = intent
            pending = nil
            pendingStatus = nil
            preview = nil
            checkPreview = nil
            confirmedID = transaction?.id
            checkReceipt = check
            if let recovery { recoveryReceipt = recovery }
            if let audit {
                auditReceipt = audit
                if !isAttribution { auditRefreshID = audit.id }
            }
            message = confirmation
            selectedAccountID = nil
            if recovery == nil && !isAttribution {
                _ = await read(generation: generation, keepingContext: isContextualAudit)
            }
            return transaction
        } catch is CancellationError {
            return nil
        } catch APIError.mvpConflict(code: "STALE_REVISION") where !lookup {
            do {
                let terms = try JSONDecoder().decode(RevisionTerms.self, from: intent.body)
                let latest = try await service.read(generation: generation, accountID: intent.accountID)
                try await identify(latest, generation: generation)
                guard latest.account?.id == intent.accountID,
                      let revision = latest.revision.flatMap(Int64.init),
                      let expected = Int64(terms.expectedRevision), revision > expected else {
                    message = Self.pendingRecoveryMessage
                    return nil
                }
                _ = await read(generation: generation, keepingContext: isAttribution || isContextualAudit)
                message = String(localized: "A conta mudou. O envio continua reservado. Encerre sem efeito antes de revisar e confirmar novos dados.")
            } catch is CancellationError {
                return nil
            } catch {
                message = Self.pendingRecoveryMessage
            }
        } catch PendingOutcome.unknown {
            message = Self.pendingRecoveryMessage
        } catch APIError.mvpConflict(code: "INTENT_CLOSED_NO_EFFECT") {
            pendingStatus = .closedNoEffect
            message = String(localized: "Este envio foi encerrado sem efeito. Confirme para liberar o armazenamento local.")
        } catch APIError.mvpConflict(code: "INTENT_RESUBMISSION_EXPIRED") {
            message = String(localized: "O prazo de reapresentação expirou. O resultado ainda precisa ser consultado ou encerrado pelo servidor.")
        } catch APIError.mvpConflict(code: "IDEMPOTENCY_CONFLICT") {
            message = String(localized: "A chave do envio entrou em conflito. Este envio continua pendente para verificação.")
        } catch {
            message = intent.operation == .recovery || isAttribution
                ? Self.pendingRecoveryMessage
                : String(localized: "A confirmação está pendente. Tente recuperar o mesmo envio.")
        }
        return nil
    }

    private struct RevisionTerms: Decodable {
        let expectedRevision: String
    }

    private enum PendingOutcome: Error {
        case unknown
    }

    private func outcome<Response: Decodable & Sendable>(
        _ intent: MvpIntent, generation: Int, lookup: Bool, proofID: UUID? = nil
    ) async throws -> Response {
        if lookup {
            guard let receipt: Response = try await service.lookupReceipt(
                intent, generation: generation, canSend: canSend
            ) else { throw PendingOutcome.unknown }
            return receipt
        }
        return try await service.send(intent, generation: generation, proofID: proofID, canSend: canSend)
    }

    private func finish(_ intent: MvpIntent, generation: Int) async throws {
        try await checkSession(generation)
        try await store.remove(intent)
        try await checkSession(generation)
        pending = nil
        pendingStatus = nil
        preview = nil
        checkPreview = nil
    }

    private func identify(_ summary: MvpAccountSummary, generation: Int) async throws {
        try await checkSession(generation)
        guard principalID == nil || principalID == summary.principalId else { throw CancellationError() }
        principalID = summary.principalId
    }

    private func checkSession(_ generation: Int) async throws {
        guard await session.hasActiveSession(generation: generation) else { throw CancellationError() }
        try Task.checkCancellation()
    }

    private static let pendingRecoveryMessage =
        String(localized: "A confirmação está pendente. O envio original continua protegido no dispositivo.")

    static func parseMinor(_ input: String) -> Int64? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = value.split(omittingEmptySubsequences: false) { $0 == "," || $0 == "." }
        guard let integer = parts.first, parts.count <= 2 else { return nil }
        let negative = integer.first == "-"
        let whole = negative ? integer.dropFirst() : integer[...]
        let fraction = parts.count == 2 ? String(parts[1]) : "00"
        guard !whole.isEmpty, (1...2).contains(fraction.count),
              (whole + fraction).utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return Int64((negative ? "-" : "") + whole + fraction + (fraction.count == 1 ? "0" : ""))
    }

    static func money(_ minor: String, locale: Locale = LenverLocale.selected) -> String {
        guard let minorUnits = Decimal(string: minor, locale: Locale(identifier: "en_US_POSIX")) else { return "—" }
        return (minorUnits / 100).formatted(.currency(code: "BRL").locale(locale))
    }
}

private nonisolated struct MvpFormSubmission: TransactionCreating {
    let submit: @MainActor @Sendable (TransactionRequest, UUID) async throws -> TransactionResponse

    func createTransaction(_ request: TransactionRequest, idempotencyKey: UUID) async throws -> TransactionResponse {
        try await submit(request, idempotencyKey)
    }
}
