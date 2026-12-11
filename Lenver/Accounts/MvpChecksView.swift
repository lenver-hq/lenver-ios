import SwiftUI

struct MvpChecksView: View {
    let model: MvpAccountViewModel
    let principalID: UUID
    let accountID: UUID
    let accountRevision: String?
    @State private var pendingOnly = false
    @State private var summary: MvpAccountSummary?
    @State private var entries: [MvpCheckEntry] = []
    @State private var nextAfter: UUID?
    @State private var loading = true
    @State private var error: String?
    @State private var requestID = UUID()
    @State private var completedRecovery: UUID?
    @State private var loadedPendingOnly: Bool?
    @State private var loadedQueryKey: String?
    @State private var attemptedQueryKey: String?

    private var queryKey: String {
        [principalID.uuidString, accountID.uuidString, accountRevision ?? "",
         pendingOnly ? "pending" : "all", model.checkReceipt?.id.uuidString ?? "",
         completedRecovery?.uuidString ?? "", model.auditRefreshID?.uuidString ?? "",
         model.auditReceipt?.id.uuidString ?? ""].joined(separator: "|")
    }

    var body: some View {
        Form {
            Picker("Exibir", selection: $pendingOnly) {
                Text("Todas as conferências").tag(false)
                Text("Somente pendências").tag(true)
            }
            .pickerStyle(.inline)
            .accessibilityIdentifier("mvp.check.filter")

            if let summary {
                Section {
                    MvpCheckAmount("Saldo calculado atual", minor: model.hasPendingBaseChange ? nil : summary.balanceMinor)
                        .accessibilityIdentifier("mvp.check.currentBalance")
                }
                let zone = summary.base.flatMap { TimeZone(identifier: $0.referenceZone) } ?? .current
                ForEach(entries) { entry in
                    Section(title(for: entry)) {
                        MvpCheckValues(
                            reference: entry.receipt.referenceAt.date, zone: zone, observed: entry.receipt.observedMinor,
                            calculated: entry.receipt.originalCalculatedMinor, difference: entry.receipt.originalDifferenceMinor
                        )
                        MvpCheckAmount("Saldo recalculado no corte", minor: model.hasPendingBaseChange ? nil : entry.calculatedAtReferenceMinor)
                        MvpCheckAmount("Divergência restante no corte", minor: model.hasPendingBaseChange ? nil : entry.remainingDifferenceMinor, showSign: true)
                            .accessibilityIdentifier("mvp.check.remainingDifference")
                        if entry.isInverted && !model.hasPendingBaseChange {
                            Text("Divergência invertida no corte")
                                .accessibilityIdentifier("mvp.check.inverted")
                        }
                        if let reason = entry.replacesReason {
                            Text("Motivo para substituir a conferência anterior: \(reason)")
                        }
                        if let reason = entry.supersededReason {
                            Text("Motivo para substituir esta conferência: \(reason)")
                        }
                        if entry.canRecover, let base = summary.base,
                           summary.baseSuspended != true, !model.hasPendingBaseChange {
                            NavigationLink("Investigar divergência") {
                                MvpRecoveryView(model: model, entry: entry, base: base, zone: zone) { receipt in
                                    completedRecovery = receipt.id
                                    Task { await model.refreshAfterRecovery() }
                                }
                            }
                            .disabled(!model.canWrite)
                            .accessibilityIdentifier("mvp.recovery.open")
                        }
                        if entry.replacesCheckId != nil {
                            Text("Substitui uma observação anterior")
                            if let author = entry.receipt.authorId {
                                Text(LocalizedStringKey(model.isCurrentPrincipal(author) ? "You" : "Another account user"))
                                    .font(.footnote)
                            }
                            if let instant = entry.receipt.createdAt {
                                Text(instant.date, format: .dateTime.day().month().year().hour().minute().second())
                                    .environment(\.timeZone, zone)
                            }
                        }
                        if entry.replacesCheckId != nil || entry.supersededBy != nil,
                           let revision = summary.revision {
                            NavigationLink("Explorar sucessão") {
                                MvpCheckLineageView(
                                    model: model, accountID: accountID,
                                    record: MvpCheckRecord(summary: summary, entry: entry), zone: zone
                                )
                            }
                            .accessibilityIdentifier("mvp.check.lineage")
                            .accessibilityValue(revision)
                        }
                        if entry.hasAttributions {
                            NavigationLink("Trilha de atribuições") {
                                MvpAttributionHistoryView(
                                    model: model, accountID: accountID, checkID: entry.id,
                                    base: summary.base,
                                    allowsChange: summary.base != nil && summary.baseSuspended != true
                                        && !model.hasPendingBaseChange,
                                    zone: zone
                                )
                            }
                        }
                        if entry.supersededBy == nil, let base = summary.base,
                           summary.baseSuspended != true, !model.hasPendingBaseChange {
                            NavigationLink("Substituir conferência") {
                                MvpAuditView(model: model, accountID: accountID, action: .replaceCheck,
                                             check: entry, base: base, coverageStart: base.coverageStart.date, zone: zone)
                            }
                            .disabled(!model.canWrite)
                            .accessibilityIdentifier("mvp.check.replace")
                        }
                    }
                }
                if entries.isEmpty && !loading && error == nil {
                    if pendingOnly && (summary.baseSuspended == true || model.hasPendingBaseChange) {
                        Text("Pendências indisponíveis. Consulte os resultados originais em Todas as conferências.")
                    } else {
                        Text(pendingOnly ? "Nenhuma divergência em aberto." : "Nenhuma conferência registrada.")
                    }
                }
                if let nextAfter, !loading {
                    Button("Carregar mais conferências") {
                        Task { await load(pending: pendingOnly, after: nextAfter) }
                    }
                }
            }
            if loading {
                ProgressView("Consultando conferências…")
            } else if let error {
                Section {
                    Text(error)
                    Button("Atualizar conferências") { Task { await load(pending: pendingOnly) } }
                }
            }
        }
        .privacySensitive()
        .navigationTitle("Conferências de saldo")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: queryKey) {
            let key = queryKey
            guard loadedQueryKey != key, attemptedQueryKey != key else { return }
            await load(pending: pendingOnly, queryKey: key)
        }
        .refreshable { await load(pending: pendingOnly) }
    }

    private func title(for entry: MvpCheckEntry) -> String {
        if entry.supersededBy != nil { return String(localized: "Conferência substituída") }
        if model.hasPendingBaseChange { return String(localized: "Recálculo indisponível") }
        return entry.status.title
    }

    private func load(pending: Bool, after: UUID? = nil, queryKey: String? = nil) async {
        let key = queryKey ?? self.queryKey
        let currentRequest = UUID()
        requestID = currentRequest
        if after == nil { attemptedQueryKey = key }
        loading = true
        error = nil
        let snapshotIsCurrent = summary?.principalId == principalID && summary?.account?.id == accountID &&
            summary?.revision == accountRevision && loadedPendingOnly == pending
        if after == nil && !snapshotIsCurrent {
            summary = nil
            entries = []
            nextAfter = nil
        }
        defer {
            if currentRequest == requestID {
                if Task.isCancelled {
                    if attemptedQueryKey == key { attemptedQueryKey = nil }
                } else {
                    loading = false
                }
            }
        }
        do {
            let page = try await model.loadChecks(accountID: accountID, pendingOnly: pending,
                                                  after: after, revision: after == nil ? nil : summary?.revision)
            try Task.checkCancellation()
            guard currentRequest == requestID, pending == pendingOnly,
                  page.summary.principalId == principalID, page.summary.account?.id == accountID else { return }
            guard page.summary.revision == accountRevision else {
                throw APIError.mvpConflict(code: "STALE_REVISION")
            }
            summary = page.summary
            loadedPendingOnly = pending
            entries = after == nil ? page.entries : entries + page.entries
            nextAfter = page.nextAfter
            loadedQueryKey = key
        } catch is CancellationError {
            return
        } catch {
            guard currentRequest == requestID, pending == pendingOnly else { return }
            if case APIError.mvpConflict(code: "STALE_REVISION") = error {
                summary = nil
                entries = []
                nextAfter = nil
                self.error = String(localized: "As conferências mudaram. Atualize para consultar a revisão atual.")
            } else {
                self.error = after == nil
                    ? String(localized: "Saldo e conferências temporariamente indisponíveis. Tente novamente.")
                    : String(localized: "Não foi possível carregar mais conferências. Os valores exibidos são da última consulta.")
            }
        }
    }
}

private struct MvpCheckLineageView: View {
    let model: MvpAccountViewModel
    let accountID: UUID
    let record: MvpCheckRecord
    let zone: TimeZone

    private var entry: MvpCheckEntry { record.entry }
    private var revision: String? { record.summary.revision }

    var body: some View {
        Form {
            Section("Identidade da conferência") {
                Text(entry.id.uuidString)
                    .font(.footnote.monospaced())
                    .textSelection(.enabled)
                    .accessibilityIdentifier("mvp.check.lineage.id")
                MvpCheckValues(
                    reference: entry.receipt.referenceAt.date, zone: zone,
                    observed: entry.receipt.observedMinor,
                    calculated: entry.receipt.originalCalculatedMinor,
                    difference: entry.receipt.originalDifferenceMinor
                )
                MvpCheckAmount("Saldo recalculado no corte", minor: entry.calculatedAtReferenceMinor)
                MvpCheckAmount("Divergência restante no corte", minor: entry.remainingDifferenceMinor, showSign: true)
            }
            if let predecessor = entry.replacesCheckId {
                Section("Substituição recebida") {
                    Text("Motivo: \(entry.replacesReason ?? "Indisponível")")
                    if let revision {
                        NavigationLink("Ver conferência anterior") {
                            MvpCheckLineageLookupView(
                                model: model, accountID: accountID, checkID: predecessor,
                                revision: revision, zone: zone
                            )
                        }
                        .accessibilityIdentifier("mvp.check.lineage.predecessor")
                    } else {
                        Text("A revisão atual não está disponível para navegar nesta trilha.")
                    }
                }
            }
            if let successor = entry.supersededBy {
                Section("Substituição sucessora") {
                    Text("Motivo: \(entry.supersededReason ?? "Indisponível")")
                    if let revision {
                        NavigationLink("Ver conferência sucessora") {
                            MvpCheckLineageLookupView(
                                model: model, accountID: accountID, checkID: successor,
                                revision: revision, zone: zone
                            )
                        }
                        .accessibilityIdentifier("mvp.check.lineage.successor")
                    } else {
                        Text("A revisão atual não está disponível para navegar nesta trilha.")
                    }
                }
            }
        }
        .privacySensitive()
        .environment(\.timeZone, zone)
        .navigationTitle("Sucessão da conferência")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct MvpCheckLineageLookupView: View {
    let model: MvpAccountViewModel
    let accountID: UUID
    let checkID: UUID
    let revision: String
    let zone: TimeZone
    @State private var record: MvpCheckRecord?
    @State private var failed = false

    var body: some View {
        Group {
            if let record {
                MvpCheckLineageView(model: model, accountID: accountID, record: record, zone: zone)
            } else if failed {
                ContentUnavailableView {
                    Label("Conferência indisponível", systemImage: "exclamationmark.triangle")
                } description: {
                    Text("Atualize a lista e tente novamente na revisão atual.")
                } actions: {
                    Button("Tentar novamente") { Task { await load() } }
                }
            } else {
                ProgressView("Consultando a revisão…")
            }
        }
        .task(id: model.auditRefreshID) { await load() }
    }

    private func load() async {
        failed = false
        do {
            record = try await model.loadCheck(accountID: accountID, checkID: checkID, revision: revision)
        } catch is CancellationError {
            return
        } catch {
            failed = true
        }
    }
}

struct MvpAttributionHistoryView: View {
    let model: MvpAccountViewModel
    let accountID: UUID
    let checkID: UUID
    let base: MvpAccountSummary.Base?
    let allowsChange: Bool
    let zone: TimeZone
    @State private var records: [MvpAttributionRecord]?
    @State private var failed = false

    var body: some View {
        List {
            if let records {
                ForEach(records) { record in
                    Section("Vínculo original") {
                        Text(record.evidence)
                        authorAndDate(record.authorId, record.createdAt.date)
                        LabeledContent("Movimentação") {
                            Text(record.transactionId.uuidString).textSelection(.enabled)
                        }
                        ForEach(record.decisions) { decision in
                            VStack(alignment: .leading) {
                                Text(decision.action == .withdraw ? "Atribuição retirada" : "Atribuição restaurada")
                                    .font(.headline)
                                Text("Motivo: \(decision.reason)")
                                if let evidence = decision.evidence { Text(evidence) }
                                authorAndDate(decision.authorId, decision.createdAt.date)
                            }
                        }
                        if let base, allowsChange {
                            NavigationLink(record.decisions.last?.action == .withdraw
                                           ? "Restaurar atribuição" : "Retirar atribuição") {
                                MvpAuditView(
                                    model: model, accountID: accountID,
                                    action: record.decisions.last?.action == .withdraw
                                        ? .restoreAttribution : .withdrawAttribution,
                                    attribution: record, base: base,
                                    coverageStart: base.coverageStart.date, zone: zone
                                )
                            }
                            .disabled(!model.canWrite)
                            .accessibilityIdentifier("mvp.attribution.audit")
                        }
                    }
                }
            } else if failed {
                Text("Não foi possível consultar as atribuições.")
                Button("Tentar novamente") { Task { await load() } }
            } else {
                ProgressView("Consultando atribuições…")
            }
        }
        .privacySensitive()
        .navigationTitle("Trilha de atribuições")
        .environment(\.timeZone, zone)
        .task(id: model.auditRefreshID) { await load() }
    }

    private func authorAndDate(_ authorID: UUID, _ date: Date) -> some View {
        Group {
            Text(LocalizedStringKey(model.isCurrentPrincipal(authorID) ? "You" : "Another account user"))
            Text(date, format: .dateTime.day().month().year().hour().minute().second())
        }
        .font(.footnote)
    }

    private func load() async {
        failed = false
        do {
            records = try await model.loadAttributions(accountID: accountID, checkID: checkID)
        } catch is CancellationError {
            return
        } catch {
            failed = true
        }
    }
}
