import SwiftUI
import UIKit

private struct MvpHistoryDayGroup: Identifiable {
    let id: String
    let title: String
    let entries: [MvpHistoryEntry]
}

struct MvpAccountView: View {
    private struct IncomingTrigger: Equatable {
        let documentID: UUID?
        let accountID: UUID?
        let ready: Bool
        let active: Bool
        let allowed: Bool
    }

    @State private var viewModel: MvpAccountViewModel
    @State private var ofxImportViewModel: OfxImportViewModel
    @State private var showsOfxImport = false
    @State private var receivedDocument: OfxReceivedDocument?
    @State private var receivedAccountID: UUID?
    @State private var confirmsIntentClosure = false
    @State private var amount = ""
    @State private var start = Self.initialCoverageStart
    @State private var isOpening = false
    @State private var checkBase: MvpAccountSummary.Base?
    @State private var selectedTab = 0
    @State private var movementsPath: [UUID] = []
    @State private var enteredBackground = false
    @State private var foregroundRefreshID = 0
    @FocusState private var amountFocused: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.scenePhase) private var scenePhase

    private let zone = Self.openingZone
    private let session: AuthenticationSession
    private let sessionGeneration: Int
    private let documentInbox: OfxDocumentInbox
    private let allowsIncomingPresentation: Bool
    @Environment(\.locale) private var locale
    let onSignOut: () -> Void
    let onOpenIdentity: (() -> Void)?

    private static var initialCoverageStart: Date {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-s06-ui-fixture"),
           let date = ISO8601DateFormatter().date(from: "2026-11-18T11:00:00Z") {
            return date
        }
        #endif
        return .now
    }

    private static var openingZone: TimeZone {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-s06-ui-fixture"),
           let zone = TimeZone(identifier: "America/Sao_Paulo") {
            return zone
        }
        #endif
        return .current
    }

    init(
        service: MvpAccountService, ofxImportService: OfxImportService,
        session: AuthenticationSession, store: MvpIntentStore,
        documentInbox: OfxDocumentInbox, sessionGeneration: Int, allowsIncomingPresentation: Bool,
        auditIdentity: @escaping () -> (method: String?, appleAvailable: Bool),
        onSignOut: @escaping () -> Void, onOpenIdentity: (() -> Void)? = nil
    ) {
        self.session = session
        self.sessionGeneration = sessionGeneration
        self.documentInbox = documentInbox
        self.allowsIncomingPresentation = allowsIncomingPresentation
        let accountModel = MvpAccountViewModel(
            service: service, session: session, store: store, auditIdentity: auditIdentity,
            canSend: {
                UIApplication.shared.applicationState == .active && UIApplication.shared.isProtectedDataAvailable
            }
        )
        _viewModel = State(initialValue: accountModel)
        _ofxImportViewModel = State(initialValue: OfxImportViewModel(service: ofxImportService) {
            await accountModel.refreshAfterRecovery()
        })
        self.onOpenIdentity = onOpenIdentity
        self.onSignOut = onSignOut
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            NavigationStack { home }
                .tabItem {
                    Label("Início", systemImage: "house.fill")
                        .accessibilityShowsLargeContentViewer()
                        .accessibilityIdentifier("mvp.tab.home")
                }
                .tag(0)
            movements
                .tabItem {
                    Label("Movimentações", systemImage: "list.bullet")
                        .accessibilityShowsLargeContentViewer()
                        .accessibilityIdentifier("mvp.tab.movements")
                }
                .tag(1)
            review
                .tabItem {
                    Label("Conferências", systemImage: "list.clipboard.fill")
                        .accessibilityShowsLargeContentViewer()
                        .accessibilityIdentifier("mvp.tab.review")
                }
                .tag(2)
        }
        .sheet(isPresented: Binding(
            get: { checkBase != nil },
            set: { if !$0 { checkBase = nil } }
        )) {
            if let checkBase {
                MvpCheckView(model: viewModel, base: checkBase).concealWhenInactive()
            }
        }
        .sheet(isPresented: Binding(
            get: { viewModel.transactionForm != nil },
            set: { if !$0 { viewModel.transactionForm = nil } }
        )) {
            if let form = viewModel.transactionForm {
                let base = transactionBase
                CreateTransactionView(
                    viewModel: form,
                    occurrenceRange: base.map { $0.coverageStart.date...max($0.coverageStart.date, .now) },
                    occurrenceZone: base.flatMap { TimeZone(identifier: $0.referenceZone) },
                    onClose: { viewModel.transactionForm = nil }
                )
                .concealWhenInactive()
            }
        }
        .sheet(isPresented: $showsOfxImport, onDismiss: {
            ofxImportViewModel.discardReview()
            receivedDocument = nil
            receivedAccountID = nil
        }) {
            OfxImportView(
                model: ofxImportViewModel, accountID: receivedAccountID ?? importableAccountID,
                sessionGeneration: sessionGeneration, receivedDocument: receivedDocument
            )
            .interactiveDismissDisabled(
                ofxImportViewModel.isBusy || ofxImportViewModel.operation != nil
                    || ofxImportViewModel.intent != nil || !ofxImportViewModel.pendingCheckComplete
            )
            .concealWhenInactive()
        }
        .task(id: incomingTrigger) {
            guard incomingTrigger.active, incomingTrigger.allowed, incomingTrigger.ready,
                  let id = incomingTrigger.documentID else { return }
            await openReceivedDocument(id)
        }
        .task {
            await viewModel.load(recover: true, keepSelection: true)
            if await ofxImportViewModel.recoverPending() {
                await viewModel.load(recover: false, keepSelection: true)
                selectedTab = 1
                showsOfxImport = true
            }
        }
        .task(id: foregroundRefreshID) {
            guard foregroundRefreshID > 0, scenePhase == .active,
                  viewModel.transactionForm == nil, checkBase == nil else { return }
            await viewModel.load(recover: true, keepSelection: true, foreground: true)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                enteredBackground = true
            } else if phase == .active, enteredBackground {
                enteredBackground = false
                foregroundRefreshID += 1
            }
        }
        .onChange(of: viewModel.message) { _, message in
            if let message { UIAccessibility.post(notification: .announcement, argument: message) }
        }
        .confirmationDialog(
            "Encerrar este envio sem efeito?", isPresented: $confirmsIntentClosure,
            titleVisibility: .visible
        ) {
            Button("Encerrar sem efeito", role: .destructive) {
                Task { await viewModel.closePendingIntentWithoutEffect() }
            }
            Button("Cancelar", role: .cancel) { }
        } message: {
            Text("O servidor verificará o recibo e encerrará a intenção atomicamente. Se já houver efeito, o recibo será recuperado.")
        }
    }

    private var transactionBase: MvpAccountSummary.Base? {
        guard case let .loaded(summary) = viewModel.state else { return nil }
        return summary.base
    }

    private var home: some View {
        Form {
            refreshFailure
            switch viewModel.state {
            case .loading:
                ProgressView("Consultando conta…")
            case .failed:
                Section {
                    Text("Não foi possível consultar sua conta.")
                    reloadButton
                }
            case .unavailable:
                Section {
                    Text("Saldo e histórico temporariamente indisponíveis.")
                    reloadButton
                }
            case let .loaded(summary):
                if let id = documentInbox.pendingIDs.first, importableAccountID != nil {
                    Section {
                        Button("Review received statement") {
                            Task { await openReceivedDocument(id, allowUnassigned: true) }
                        }
                        .disabled(!ofxImportViewModel.canStartImport)
                        Button("Discard received statement", role: .destructive) {
                            documentInbox.discard(id)
                        }
                    } header: {
                        Text("Received OFX statement")
                    }
                }
                accountContent(summary)
                if let base = summary.base, let accountID = summary.account?.id {
                    baseTools(base, summary: summary, accountID: accountID, suspended: summary.baseSuspended == true)
                }
                if summary.account != nil { recentMovements(summary: summary) }
            }
            submissionStatus
        }
        .privacySensitive()
        .navigationTitle("Início")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if let onOpenIdentity {
                    Button("User Account", systemImage: "person.crop.circle", action: onOpenIdentity)
                        .labelStyle(.iconOnly)
                        .accessibilityShowsLargeContentViewer()
                        .accessibilityIdentifier("identity.open")
                } else if dynamicTypeSize.isAccessibilitySize {
                    Button("Sair", systemImage: "rectangle.portrait.and.arrow.right", action: onSignOut)
                        .labelStyle(.iconOnly)
                        .accessibilityShowsLargeContentViewer()
                } else {
                    Button("Sair", action: onSignOut)
                }
            }
        }
        .refreshable { await viewModel.load(recover: true, keepSelection: true) }
    }

    private var movements: some View {
        NavigationStack(path: $movementsPath) {
            Form {
                refreshFailure
                if case let .loaded(summary) = viewModel.state, summary.account != nil {
                    historyFilters(summary: summary)
                    if let historyMessage = viewModel.historyMessage {
                        Section {
                            Text(LocalizedStringKey(historyMessage))
                            Button("Tentar novamente") {
                                Task {
                                    if viewModel.nextCursor != nil {
                                        await viewModel.loadMore()
                                    } else {
                                        await viewModel.applyHistoryFilters(in: referenceZone(summary))
                                    }
                                }
                            }
                        }
                    } else if viewModel.entries.isEmpty && !viewModel.historyLoading {
                        ContentUnavailableView.search(text: viewModel.historySearch)
                    }
                    ForEach(historyGroups(summary: summary)) { group in
                        Section {
                            ForEach(group.entries) { entry in
                                NavigationLink(value: entry.id) {
                                    historyRow(entry, zone: referenceZone(summary), includesSectionDate: true)
                                }
                                .accessibilityIdentifier("mvp.history.entry")
                            }
                        } header: {
                            Text(group.title)
                                .font(.headline)
                                .foregroundStyle(LenverVisualFoundation.Palette.moneyText)
                                .textCase(nil)
                        }
                    }
                    if viewModel.historyLoading && viewModel.entries.isEmpty {
                        ProgressView("Consultando movimentações…")
                    }
                    if viewModel.nextCursor != nil {
                        Button("Carregar mais movimentações") { Task { await viewModel.loadMore() } }
                            .disabled(viewModel.historyLoading)
                    }
                } else {
                    stateMessage
                }
            }
            .searchable(
                text: $viewModel.historySearch,
                placement: .navigationBarDrawer(
                    displayMode: dynamicTypeSize.isAccessibilitySize ? .automatic : .always
                ),
                prompt: Text("Buscar por descrição")
            )
            .accessibilityIdentifier("mvp.history.list")
            .privacySensitive()
            .navigationTitle("Movimentações")
            .toolbar {
                if importableAccountID != nil {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Import statement", systemImage: "square.and.arrow.down") {
                            showsOfxImport = true
                        }
                        .accessibilityIdentifier("mvp.ofx.import")
                        .disabled(!ofxImportViewModel.canStartImport)
                    }
                }
            }
            .navigationDestination(for: UUID.self) { entryID in
                if case let .loaded(summary) = viewModel.state,
                   let entry = viewModel.entries.first(where: { $0.id == entryID }) {
                    movementDetail(entry, summary: summary)
                } else {
                    ContentUnavailableView("Movimentação indisponível", systemImage: "list.bullet")
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .task(id: "\(viewModel.historyFilterKey)|\(currentReferenceZone.identifier)") {
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                guard !Task.isCancelled else { return }
                await viewModel.applyHistoryFilters(in: currentReferenceZone)
            }
            .refreshable { await viewModel.load(recover: false, keepSelection: true) }
        }
    }

    private var importableAccountID: UUID? {
        guard case let .loaded(summary) = viewModel.state, summary.status == .available else { return nil }
        return summary.account?.id
    }

    private var incomingTrigger: IncomingTrigger {
        IncomingTrigger(
            documentID: documentInbox.automaticID, accountID: importableAccountID,
            ready: ofxImportViewModel.canStartImport, active: scenePhase == .active,
            allowed: allowsIncomingPresentation
        )
    }

    @MainActor
    private func openReceivedDocument(_ id: UUID, allowUnassigned: Bool = false) async {
        guard canPresentReceived, let accountID = importableAccountID else { return }
        guard await session.hasActiveSession(generation: sessionGeneration),
              !Task.isCancelled, canPresentReceived, importableAccountID == accountID,
              let document = documentInbox.take(
                id, session: OfxDocumentSession(generation: sessionGeneration, environmentID: ofxImportViewModel.environmentID),
                allowUnassigned: allowUnassigned
              ) else { return }
        receivedDocument = document
        receivedAccountID = accountID
        selectedTab = 0
        showsOfxImport = true
    }

    private var canPresentReceived: Bool {
        allowsIncomingPresentation && scenePhase == .active && !showsOfxImport
            && checkBase == nil && viewModel.transactionForm == nil && !confirmsIntentClosure
            && ofxImportViewModel.canStartImport
    }

    @ViewBuilder
    private var refreshFailure: some View {
        if viewModel.refreshFailed {
            Section {
                Label("Não foi possível consultar sua conta.", systemImage: "exclamationmark.circle")
                reloadButton
            }
        }
    }

    private var review: some View {
        NavigationStack {
            Group {
                if case let .loaded(summary) = viewModel.state,
                   let accountID = summary.account?.id {
                    MvpChecksView(
                        model: viewModel, principalID: summary.principalId,
                        accountID: accountID, accountRevision: summary.revision
                    )
                    .id("\(summary.principalId.uuidString)-\(accountID.uuidString)")
                    .toolbar {
                        if summary.status == .available, let base = summary.base {
                            ToolbarItem(placement: .primaryAction) {
                                Button("Conferir saldo", systemImage: "plus") {
                                    viewModel.editCheck()
                                    checkBase = base
                                }
                                .disabled(!viewModel.canWrite)
                            }
                        }
                    }
                } else {
                    Form { stateMessage }
                        .navigationTitle("Conferências")
                }
            }
        }
    }

    @ViewBuilder
    private var stateMessage: some View {
        switch viewModel.state {
        case .loading:
            ProgressView("Consultando conta…")
        case .failed, .unavailable:
            Section {
                Text("Saldo e histórico temporariamente indisponíveis.")
                reloadButton
            }
        case .loaded:
            Text("Abra uma conta pessoal para consultar esta área.")
        }
    }

    @ViewBuilder
    private func accountContent(_ summary: MvpAccountSummary) -> some View {
        switch summary.status {
        case .noAccount:
            if isOpening {
                openingForm()
            } else {
                Section {
                    Text("Você ainda não tem uma conta pessoal ativa.")
                    Button("Abrir conta pessoal em reais") { isOpening = true }
                        .buttonStyle(.borderedProminent)
                        .tint(LenverVisualFoundation.Palette.action)
                        .foregroundStyle(LenverVisualFoundation.Palette.actionLabel)
                        .disabled(!viewModel.canWrite)
                }
                if !summary.legacyAccounts.isEmpty {
                    Section("Contas existentes") {
                        ForEach(summary.legacyAccounts) { account in
                            Button(account.name) {
                                Task { await viewModel.load(accountID: account.id) }
                            }
                        }
                    }
                }
            }
        case .baseRequired:
            Section("Saldo") {
                Text(summary.account?.name ?? "Conta existente")
                Text("Saldo indisponível. Esta conta ainda não tem uma base confirmada.")
                if summary.legacyAdoptionAvailable == true, summary.account != nil, !isOpening {
                    Button("Definir base para esta conta") { isOpening = true }
                        .buttonStyle(.borderedProminent)
                        .tint(LenverVisualFoundation.Palette.action)
                        .foregroundStyle(LenverVisualFoundation.Palette.actionLabel)
                        .disabled(!viewModel.canWrite)
                }
                Button("Voltar à conta pessoal") {
                    isOpening = false
                    viewModel.edit()
                    Task { await viewModel.load() }
                }
            }
            if isOpening, summary.legacyAdoptionAvailable == true, let account = summary.account {
                openingForm(adopting: account)
            }
        case .unavailable:
            Section("Saldo") {
                Text(summary.baseSuspended == true
                     ? "Saldo e recálculos suspensos até a revisão da base."
                     : "Saldo indisponível para este horário.")
                    .accessibilityIdentifier("mvp.base.suspended")
            }
        case .available:
            Section("Saldo atual") {
                if viewModel.hasPendingBaseChange {
                    Text("Saldo indisponível enquanto o envio aguarda confirmação.")
                } else if let balance = summary.balanceMinor {
                    LenverMoneyText(
                        minorUnits: balance,
                        sign: "",
                        font: .largeTitle.weight(.semibold)
                    )
                        .accessibilityIdentifier("mvp.account.balance")
                }
                Text("Consultado em \(dateLabel(summary.asOf.date, in: referenceZone(summary)))")
            }
            if let check = viewModel.checkReceipt, let base = summary.base {
                Section("Conferência confirmada") {
                    MvpCheckValues(
                        reference: check.referenceAt.date, zone: TimeZone(identifier: base.referenceZone) ?? zone,
                        observed: check.observedMinor, calculated: check.originalCalculatedMinor,
                        difference: check.originalDifferenceMinor
                    )
                    Button("Registrar movimentação") { viewModel.startTransaction() }
                        .buttonStyle(.borderedProminent)
                        .tint(LenverVisualFoundation.Palette.action)
                        .foregroundStyle(LenverVisualFoundation.Palette.actionLabel)
                        .disabled(!viewModel.canWrite)
                }
            }
            Section {
                if viewModel.checkReceipt == nil {
                    Button("Registrar movimentação") { viewModel.startTransaction() }
                        .buttonStyle(.borderedProminent)
                        .tint(LenverVisualFoundation.Palette.action)
                        .foregroundStyle(LenverVisualFoundation.Palette.actionLabel)
                        .disabled(!viewModel.canWrite)
                }
                if let base = summary.base {
                    Button("Conferir saldo") {
                        viewModel.editCheck()
                        checkBase = base
                    }
                    .buttonStyle(.borderless)
                    .tint(LenverVisualFoundation.Palette.action)
                    .disabled(!viewModel.canWrite)
                }
                if let accountID = summary.account?.id {
                    NavigationLink("Conferências e pendências") {
                        MvpChecksView(
                            model: viewModel, principalID: summary.principalId,
                            accountID: accountID, accountRevision: summary.revision
                        )
                        .id("\(summary.principalId.uuidString)-\(accountID.uuidString)")
                    }
                    .accessibilityIdentifier("mvp.checks.open")
                }
            }
        }
    }

    private var reloadButton: some View {
        Button("Tentar novamente") { Task { await viewModel.load(recover: true, keepSelection: true) } }
    }

    private func baseTools(
        _ base: MvpAccountSummary.Base, summary: MvpAccountSummary, accountID: UUID, suspended: Bool
    ) -> some View {
        let referenceZone = TimeZone(identifier: base.referenceZone) ?? zone
        return Section(suspended ? "Base em revisão" : "Base confirmada") {
            if !suspended && !viewModel.hasPendingBaseChange {
                LabeledContent("Saldo inicial", value: MvpAccountViewModel.money(base.baseMinor))
                LabeledContent("Início da cobertura", value: coverageLabel(base.coverageStart.date, in: base.referenceZone))
            }
            if suspended {
                NavigationLink("Conferências e pendências") {
                    MvpChecksView(
                        model: viewModel, principalID: summary.principalId,
                        accountID: accountID, accountRevision: summary.revision
                    )
                    .id("\(summary.principalId.uuidString)-\(accountID.uuidString)")
                }
                .accessibilityIdentifier("mvp.checks.open")
            }
            NavigationLink("Histórico da base") {
                MvpBaseVersionsView(model: viewModel, accountID: accountID)
            }
            .accessibilityIdentifier("mvp.base.versions")
            baseAction(.correctBase, accountID: accountID, base: base, zone: referenceZone)
            if !suspended {
                baseAction(.suspendBase, accountID: accountID, base: base, zone: referenceZone)
            }
        }
    }

    private func baseAction(_ action: MvpAuditInput.Action, accountID: UUID,
                            base: MvpAccountSummary.Base, zone: TimeZone) -> some View {
        NavigationLink {
            MvpAuditView(model: viewModel, accountID: accountID, action: action, base: base,
                         coverageStart: base.coverageStart.date, zone: zone)
        } label: {
            Text(action.title)
        }
        .accessibilityIdentifier("mvp.audit.open.\(action.rawValue)")
        .disabled(!viewModel.canWrite)
    }

    @ViewBuilder
    private var submissionStatus: some View {
        let isPending = viewModel.hasPendingOpening || viewModel.hasPendingTransaction || viewModel.hasPendingCheck || viewModel.hasPendingRecovery || viewModel.hasPendingAudit
        if isPending || viewModel.hasUnacknowledgedReceipt || viewModel.message != nil || viewModel.confirmedID != nil {
            Section("Envio") {
                if isPending {
                    if viewModel.busy {
                        ProgressView("Consultando confirmação do envio…")
                    } else {
                        Text(viewModel.message ?? String(localized: "Envio pendente de confirmação."))
                            .accessibilityIdentifier("mvp.intent.pending")
                        Button("Consultar envio") { Task { await viewModel.consultPendingOutcome() } }
                            .accessibilityIdentifier("mvp.intent.retry")
                        if !viewModel.hasPendingContextualAudit && viewModel.pendingStatus != .closedNoEffect {
                            Button("Reapresentar envio") { Task { await viewModel.resubmitPendingIntent() } }
                                .accessibilityIdentifier("mvp.intent.resubmit")
                        }
                        if viewModel.hasPendingContextualAudit {
                            Text("A reapresentação desta alteração exige nova confirmação contextual na tela da alteração.")
                        }
                        Button("Encerrar sem efeito", role: .destructive) {
                            confirmsIntentClosure = true
                        }
                        .accessibilityIdentifier("mvp.intent.close")
                    }
                } else if let message = viewModel.message {
                    Text(LocalizedStringKey(message)).accessibilityIdentifier("mvp.account.message")
                }
                if let id = viewModel.confirmedID {
                    VStack(alignment: .leading) {
                        Text("Identificador do lançamento")
                        Text(id.uuidString)
                            .font(.footnote.monospaced())
                            .textSelection(.enabled)
                            .accessibilityIdentifier("mvp.transaction.confirmedID")
                    }
                }
                if let id = viewModel.unacknowledgedReceiptID {
                    LabeledContent("Identificador do recibo") {
                        Text(id.uuidString)
                            .font(.footnote.monospaced())
                            .textSelection(.enabled)
                            .accessibilityIdentifier("mvp.intent.receiptID")
                    }
                }
                if viewModel.hasUnacknowledgedReceipt {
                    Button("Concluir envio") { Task { await viewModel.acknowledgeReceipt() } }
                        .disabled(viewModel.busy)
                        .accessibilityIdentifier("mvp.intent.acknowledge")
                }
            }
        }
    }

    private func recentMovements(summary: MvpAccountSummary) -> some View {
        Section("Movimentações recentes") {
            if !viewModel.recentHistoryAvailable {
                if viewModel.historyLoading {
                    ProgressView("Consultando movimentações…")
                } else {
                    Text("Movimentações recentes indisponíveis. Atualize para consultar.")
                }
            } else if viewModel.recentEntries.isEmpty {
                Text("Nenhuma movimentação registrada.")
            }
            if let accountID = summary.account?.id {
                ForEach(viewModel.recentEntries.prefix(3)) { entry in
                    NavigationLink {
                        MvpMovementAuditView(model: viewModel, entry: entry, accountID: accountID,
                                             base: summary.base,
                                             allowsAudit: summary.base != nil && summary.baseSuspended != true
                                                && !viewModel.hasPendingBaseChange,
                                             zone: referenceZone(summary))
                    } label: {
                        historyRow(entry, zone: referenceZone(summary))
                    }
                    .accessibilityIdentifier("mvp.home.recentMovement")
                }
            }
            Button("Ver todas as movimentações") {
                movementsPath.removeAll()
                selectedTab = 1
            }
                .buttonStyle(.borderless)
                .tint(LenverVisualFoundation.Palette.action)
                .accessibilityIdentifier("mvp.history.open")
        }
    }

    private func historyFilters(summary: MvpAccountSummary) -> some View {
        let referenceZone = referenceZone(summary)
        return Group {
            Section("Período") {
                if summary.base != nil && viewModel.historyStartDate == nil && viewModel.historyEndDate == nil {
                    Text("Todas as datas")
                        .foregroundStyle(LenverVisualFoundation.Palette.secondaryText)
                }
                if summary.base != nil {
                    if viewModel.historyStartDate != nil {
                        historyDatePicker("Data inicial", selection: historyStartBinding, zone: referenceZone,
                                          identifier: "mvp.history.startDate")
                        Button("Remover data inicial") { viewModel.historyStartDate = nil }
                            .tint(LenverVisualFoundation.Palette.action)
                    } else {
                        Button("Filtrar a partir de") { updateHistoryStart(.now) }
                            .tint(LenverVisualFoundation.Palette.action)
                    }
                    if viewModel.historyEndDate != nil {
                        historyDatePicker("Data final", selection: historyEndBinding, zone: referenceZone,
                                          identifier: "mvp.history.endDate")
                        Button("Remover data final") { viewModel.historyEndDate = nil }
                            .tint(LenverVisualFoundation.Palette.action)
                    } else {
                        Button("Filtrar até") { updateHistoryEnd(.now) }
                            .tint(LenverVisualFoundation.Palette.action)
                    }
                } else {
                    Text("O período fica disponível após confirmar a zona de referência da conta.")
                        .font(.footnote)
                }
            }
            Section {
                Picker("Tipo", selection: $viewModel.historyType) {
                    Text("Todas").tag(MvpAccountViewModel.HistoryType.all)
                    Text("Receitas").tag(MvpAccountViewModel.HistoryType.income)
                    Text("Despesas").tag(MvpAccountViewModel.HistoryType.expense)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .tint(LenverVisualFoundation.Palette.action)
                .accessibilityIdentifier("mvp.history.type")
            }
            if viewModel.historyType != .all || viewModel.historyStartDate != nil ||
                viewModel.historyEndDate != nil {
                Section {
                    Button("Limpar filtros", action: viewModel.clearHistoryFilters)
                        .buttonStyle(.borderless)
                        .tint(LenverVisualFoundation.Palette.action)
                }
            }
        }
    }

    private func historyDatePicker(
        _ title: LocalizedStringKey, selection: Binding<Date>, zone: TimeZone, identifier: String
    ) -> some View {
        let picker = DatePicker(title, selection: selection, displayedComponents: .date)
            .environment(\.timeZone, zone)
            .tint(LenverVisualFoundation.Palette.action)

        return Group {
            if horizontalSizeClass == .compact && dynamicTypeSize.isAccessibilitySize {
                let format = Date.FormatStyle(date: .numeric, time: .omitted, locale: locale, timeZone: zone)
                DisclosureGroup {
                    picker
                        .datePickerStyle(.graphical)
                        .labelsHidden()
                        .accessibilityIdentifier(identifier)
                } label: {
                    VStack(alignment: .leading) {
                        Text(title)
                        Text(selection.wrappedValue.formatted(format))
                            .accessibilityIdentifier("\(identifier).value")
                    }
                }
            } else {
                picker.accessibilityIdentifier(identifier)
            }
        }
    }

    private var historyStartBinding: Binding<Date> {
        Binding(
            get: { viewModel.historyStartDate ?? .now },
            set: updateHistoryStart
        )
    }

    private var historyEndBinding: Binding<Date> {
        Binding(
            get: { viewModel.historyEndDate ?? .now },
            set: updateHistoryEnd
        )
    }

    private func updateHistoryStart(_ date: Date) {
        viewModel.historyStartDate = date
        if let end = viewModel.historyEndDate, end < date { viewModel.historyEndDate = date }
    }

    private func updateHistoryEnd(_ date: Date) {
        viewModel.historyEndDate = date
        if let start = viewModel.historyStartDate, start > date { viewModel.historyStartDate = date }
    }

    private func historyGroups(summary: MvpAccountSummary) -> [MvpHistoryDayGroup] {
        let referenceZone = referenceZone(summary)
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = referenceZone
        formatter.dateFormat = "yyyy-MM-dd"
        let grouped = Dictionary(grouping: viewModel.entries) { entry in
            if let day = entry.occurrenceDay { return day }
            return entry.occurredAt.map { formatter.string(from: $0.date) } ?? "invalid-occurrence"
        }
        return grouped.keys.sorted(by: >).compactMap { day in
            guard let entries = grouped[day] else { return nil }
            formatter.dateFormat = "yyyy-MM-dd"
            guard let date = formatter.date(from: day) else {
                return MvpHistoryDayGroup(id: day, title: day, entries: entries)
            }
            let title = date.formatted(Date.FormatStyle(
                date: .abbreviated, time: .omitted, locale: locale, timeZone: referenceZone
            ))
            return MvpHistoryDayGroup(id: day, title: title, entries: entries)
        }
    }

    @ViewBuilder
    private func movementDetail(_ entry: MvpHistoryEntry, summary: MvpAccountSummary) -> some View {
        if let accountID = summary.account?.id {
            MvpMovementAuditView(model: viewModel, entry: entry, accountID: accountID, base: summary.base,
                                 allowsAudit: summary.base != nil && summary.baseSuspended != true
                                    && !viewModel.hasPendingBaseChange,
                                 zone: referenceZone(summary))
        } else {
            ContentUnavailableView("Conta indisponível", systemImage: "tray")
        }
    }

    private func referenceZone(_ summary: MvpAccountSummary) -> TimeZone {
        summary.base.flatMap { TimeZone(identifier: $0.referenceZone) } ?? zone
    }

    private var currentReferenceZone: TimeZone {
        guard case let .loaded(summary) = viewModel.state else { return zone }
        return referenceZone(summary)
    }

    private func historyRow(
        _ entry: MvpHistoryEntry,
        zone: TimeZone,
        includesSectionDate: Bool = false
    ) -> some View {
        let amountSign = entry.type == .income ? "+" : "−"
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    movementTitle(entry)
                    movementSupportingText(entry, zone: zone, includesSectionDate: includesSectionDate)
                }
                .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                LenverMoneyText(minorUnits: entry.amountMinor, sign: amountSign)
                    .fixedSize(horizontal: true, vertical: false)
            }

            VStack(alignment: .leading, spacing: 4) {
                movementTitle(entry)
                LenverMoneyText(minorUnits: entry.amountMinor, sign: amountSign)
                movementSupportingText(entry, zone: zone, includesSectionDate: includesSectionDate)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func movementTitle(_ entry: MvpHistoryEntry) -> Text {
        if let description = entry.description, !description.isEmpty {
            return Text(description)
        }
        return Text(entry.type == .income ? "Receita" : "Despesa")
    }

    @ViewBuilder
    private func movementSupportingText(
        _ entry: MvpHistoryEntry,
        zone: TimeZone,
        includesSectionDate: Bool
    ) -> some View {
        if let day = entry.occurrenceDay {
            let localizedDay = MvpRecoveryTime.occurrenceDayLabel(day, in: zone, locale: locale)
            Text(includesSectionDate ? "Sem hora informada" : "Dia \(localizedDay), sem hora informada")
                .font(.subheadline)
                .foregroundStyle(LenverVisualFoundation.Palette.secondaryText)
        } else if let occurredAt = entry.occurredAt {
            if includesSectionDate {
                let format = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: zone)
                Text(occurredAt.date.formatted(format))
                    .font(.subheadline)
                    .foregroundStyle(.primary)
            } else {
                Text(dateLabel(occurredAt.date, in: zone))
                    .font(.subheadline)
                    .foregroundStyle(LenverVisualFoundation.Palette.secondaryText)
            }
        }
        if entry.auditAction == "invalidate" {
            Text("Invalidado, sem efeito no saldo")
                .font(.footnote)
                .foregroundStyle(LenverVisualFoundation.Palette.secondaryText)
        }
        if entry.auditAction == "correct" {
            Text("Corrigido")
                .font(.footnote)
                .foregroundStyle(LenverVisualFoundation.Palette.secondaryText)
        }
        switch entry.coverage {
        case .covered: EmptyView()
        case .beforeBase:
            Text("Anterior ao início da cobertura")
                .font(.footnote)
                .foregroundStyle(LenverVisualFoundation.Palette.secondaryText)
        case .afterCut:
            Text("Posterior ao horário consultado")
                .font(.footnote)
                .foregroundStyle(LenverVisualFoundation.Palette.secondaryText)
        case .noBase:
            Text("Conta sem base confirmada")
                .font(.footnote)
                .foregroundStyle(LenverVisualFoundation.Palette.secondaryText)
        }
    }

    @ViewBuilder
    private func openingForm(adopting account: MvpAccountSummary.Account? = nil) -> some View {
        if let preview = viewModel.preview {
            Section("Revise a base inicial") {
                if let account {
                    LabeledContent("Conta existente", value: account.name)
                }
                LabeledContent("Saldo inicial", value: MvpAccountViewModel.money(preview.baseMinor))
                LabeledContent("Início da cobertura", value: coverageLabel(preview.coverageStart, in: preview.referenceZone))
                Text("O saldo inicial deve refletir o momento imediatamente anterior ao início da cobertura.")
                if viewModel.busy {
                    ProgressView("Confirmando abertura…")
                } else {
                    Button(account == nil ? "Confirmar abertura" : "Confirmar adoção") {
                        Task { await viewModel.confirm() }
                    }
                        .disabled(!viewModel.canWrite)
                    Button("Editar base") { viewModel.edit() }
                }
            }
        } else {
            Section("Base inicial") {
                TextField("Saldo inicial em reais", text: $amount)
                    .keyboardType(.numbersAndPunctuation)
                    .focused($amountFocused)
                    .accessibilityIdentifier("mvp.account.openingAmount")
                DatePicker("Início da cobertura", selection: $start, in: ...Date.now)
                    .environment(\.timeZone, zone)
                    .environment(\.locale, locale)
                Text("Informe o saldo imediatamente anterior à data e hora escolhidas. Zero e valores negativos são válidos.")
                if viewModel.busy {
                    ProgressView("Revisando base…")
                } else {
                    Button(account == nil ? "Revisar abertura" : "Revisar adoção") {
                        amountFocused = false
                        let minute = Date(timeIntervalSince1970: floor(start.timeIntervalSince1970 / 60) * 60)
                        Task {
                            await viewModel.review(amount: amount, start: minute, zone: zone, accountID: account?.id)
                        }
                    }
                    .disabled(!viewModel.canWrite)
                    Button("Cancelar", role: .cancel) { isOpening = false }
                }
            }
            .disabled(viewModel.busy)
        }
    }

    private func coverageLabel(_ date: Date, in identifier: String) -> String {
        let referenceZone = TimeZone(identifier: identifier) ?? zone
        return "\(dateLabel(date, in: referenceZone)) (\(identifier))"
    }

    private func dateLabel(_ date: Date, in timeZone: TimeZone) -> String {
        let format = Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale, timeZone: timeZone)
        return date.formatted(format)
    }
}
