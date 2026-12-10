import SwiftUI

struct MvpRecoveryView: View {
    let model: MvpAccountViewModel
    let entry: MvpCheckEntry
    let base: MvpAccountSummary.Base
    let zone: TimeZone
    let onCompletion: (MvpRecoveryReceipt) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var amount = ""
    @State private var day: Date
    @State private var time = ""
    @State private var repeatedInstant: Date?
    @State private var description = ""
    @State private var externalSource = ""
    @State private var externalReference = ""
    @State private var evidence = ""
    @State private var review: Review?
    @State private var finalReview: FinalReview?
    @State private var selected: Movement?
    @State private var loading = false
    @State private var error: String?
    @State private var showingHistory = false
    @State private var receipt: MvpRecoveryReceipt?

    private struct Review {
        let input: MvpRecoveryInput
        let preview: MvpRecoveryPreview
    }

    private struct FinalReview {
        let input: MvpRecoveryInput
        let preview: MvpRecoveryPreview
        let action: MvpRecoveryConfirmation.Action
        let movement: Movement?
        let evidence: String
    }

    fileprivate struct Movement: Identifiable {
        let id: UUID
        let amount: String
        let description: String?
        let instant: Date?
        let day: String?

        var title: String { description ?? String(localized: "Despesa sem descrição") }

        func occurrence(in zone: TimeZone) -> String {
            if let day {
                let localizedDay = MvpRecoveryTime.occurrenceDayLabel(day, in: zone)
                return String(localized: "Dia \(localizedDay), sem hora informada")
            }
            guard let instant else { return String(localized: "Data indisponível") }
            var format = Date.FormatStyle(date: .abbreviated, time: .standard, locale: LenverLocale.selected)
            format.timeZone = zone
            return "\(instant.formatted(format)) (\(MvpRecoveryTime.offset(instant, in: zone)))"
        }
    }

    init(model: MvpAccountViewModel, entry: MvpCheckEntry, base: MvpAccountSummary.Base, zone: TimeZone,
         onCompletion: @escaping (MvpRecoveryReceipt) -> Void) {
        self.model = model
        self.entry = entry
        self.base = base
        self.zone = zone
        self.onCompletion = onCompletion
        _day = State(initialValue: entry.receipt.referenceAt.date)
    }

    var body: some View {
        Form {
            if let receipt {
                Section("Recibo de recuperação") {
                    LabeledContent("Identificador do recibo", value: receipt.id.uuidString)
                        .accessibilityIdentifier("mvp.recovery.receipt")
                    LabeledContent("Identificador da despesa", value: receipt.transactionId.uuidString)
                    LabeledContent("Revisão da conta", value: receipt.revision)
                    Button("Concluir") { dismiss() }
                        .accessibilityIdentifier("mvp.recovery.done")
                }
            } else {
                investigationSections
            }
        }
        .privacySensitive()
        .navigationTitle("Investigar divergência")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(model.busy && finalReview != nil && receipt == nil)
        .environment(\.timeZone, zone)
        .scrollDismissesKeyboard(.interactively)
        .sheet(isPresented: $showingHistory) {
            if let review {
                MvpRecoveryHistory(
                    model: model, accountID: entry.receipt.accountId, revision: review.preview.revision,
                    reference: entry.receipt.referenceAt.date, zone: zone
                ) { movement in
                    selected = movement
                    showingHistory = false
                }
                .concealWhenInactive()
            }
        }
        .onChange(of: error) { _, error in
            if let error { AccessibilityNotification.Announcement(error).post() }
        }
        .onChange(of: evidence) { finalReview = nil }
        .onChange(of: selected?.id) { finalReview = nil }
        .onDisappear {
            if let receipt { onCompletion(receipt) }
        }
    }

    @ViewBuilder
    private var investigationSections: some View {
        Section("Conferência de saldo") {
            Text(entry.receipt.referenceAt.date, format: .dateTime.day().month().year().hour().minute().second())
                .environment(\.timeZone, zone)
            MvpCheckAmount("Saldo informado", minor: entry.receipt.observedMinor)
            MvpCheckAmount("Saldo calculado na conferência", minor: entry.receipt.originalCalculatedMinor)
            MvpCheckAmount(
                model.hasPendingRecovery ? "Divergência na última consulta" : "Divergência restante no corte",
                minor: finalReview?.preview.remainingDifferenceMinor ?? review?.preview.remainingDifferenceMinor ?? entry.remainingDifferenceMinor,
                showSign: true
            )
        }
        if model.hasPendingRecovery {
            Section("Envio pendente") {
                Text(model.message ?? String(localized: "Aguardando confirmação do envio."))
                    .accessibilityIdentifier("mvp.recovery.pending")
            }
        } else if let finalReview {
            finalReviewSections(finalReview)
        } else if let review {
            reviewSections(review)
        } else {
            inputSections
        }
        if let error { Text(error).accessibilityIdentifier("mvp.recovery.error") }
        if loading || model.busy { ProgressView("Consultando recuperação…") }
        if !model.hasPendingRecovery {
            Button("Adiar decisão") { dismiss() }
                .accessibilityIdentifier("mvp.recovery.defer")
                .disabled(model.busy || loading)
        }
    }

    @ViewBuilder
    private var inputSections: some View {
        Section("Despesa a investigar") {
            TextField("Valor em reais", text: $amount)
                .keyboardType(.decimalPad)
                .accessibilityIdentifier("mvp.recovery.amount")
            DatePicker("Dia da despesa", selection: $day, in: base.coverageStart.date...entry.receipt.referenceAt.date, displayedComponents: .date)
                .accessibilityIdentifier("mvp.recovery.day")
            TextField("Hora, se conhecida (HH:mm:ss)", text: $time)
                .keyboardType(.numbersAndPunctuation)
                .accessibilityIdentifier("mvp.recovery.time")
                .onChange(of: time) { repeatedInstant = nil }
                .onChange(of: day) { repeatedInstant = nil }
            let instants = MvpRecoveryTime.instants(for: time, on: day, in: zone)
            if instants.count > 1 {
                Picker("A hora ocorreu duas vezes neste dia", selection: $repeatedInstant) {
                    Text("Escolha o fuso da hora").tag(nil as Date?)
                    ForEach(instants, id: \.self) { instant in
                        Text(MvpRecoveryTime.offset(instant, in: zone))
                            .tag(Optional(instant))
                    }
                }
                .pickerStyle(.inline)
            }
            TextField("Descrição, se conhecida", text: $description)
                .accessibilityIdentifier("mvp.recovery.description")
        }
        Section("Referência externa opcional") {
            TextField("Origem (ex. banco-a)", text: $externalSource)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            TextField("Identificador fornecido pela origem", text: $externalReference)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
        Button("Buscar possíveis lançamentos") { Task { await loadPreview() } }
            .disabled(loading)
            .accessibilityIdentifier("mvp.recovery.preview")
    }

    @ViewBuilder
    private func reviewSections(_ review: Review) -> some View {
        Section("Dados informados") {
            MvpCheckAmount("Valor da despesa", minor: review.input.amountMinor)
            if let instant = review.input.occurredAt {
                LabeledContent("Ocorrência", value: Movement(id: entry.id, amount: review.input.amountMinor,
                                                            description: nil, instant: instant, day: nil).occurrence(in: zone))
            } else {
                LabeledContent("Ocorrência", value: String(localized: "Dia \(MvpRecoveryTime.occurrenceDayLabel(review.input.day, in: zone)), sem hora informada"))
            }
            if let description = review.input.description {
                LabeledContent("Descrição", value: description)
            }
            if let source = review.input.externalSource, let reference = review.input.externalReference {
                LabeledContent("Referência externa", value: "\(source) · \(reference)")
            }
            if let dateError = dateMessage(review.preview.dateStatus) { Text(dateError) }
            if let existingRecovery = review.preview.existingRecovery {
                Text("A referência externa já identifica uma recuperação. Confira o lançamento no histórico ou revise a referência.")
                NavigationLink("Trilha de atribuições") {
                    MvpAttributionHistoryView(
                        model: model, accountID: entry.receipt.accountId,
                        checkID: existingRecovery.checkId, base: base,
                        allowsChange: false, zone: zone
                    )
                }
            }
            Button("Editar dados informados") {
                self.review = nil
                selected = nil
                error = nil
            }
        }
        Section("Possíveis lançamentos") {
            if review.preview.candidates.isEmpty { Text("Nenhuma sugestão para o valor e o dia informados.") }
            ForEach(review.preview.candidates) { candidate in
                let movement = Movement(id: candidate.id, amount: candidate.amountMinor, description: candidate.description,
                                        instant: candidate.occurredAt?.date, day: candidate.occurrenceDay)
                Button {
                    selected = movement
                } label: {
                    MvpRecoveryMovementRow(movement: movement, zone: zone)
                }
                .disabled(candidate.alreadyLinked && review.preview.existingRecovery?.transactionId != candidate.id)
                .accessibilityIdentifier("mvp.recovery.candidate")
                if candidate.alreadyLinked { Text("Já vinculado a esta conferência") }
            }
            Button("Escolher no histórico") { showingHistory = true }
                .accessibilityIdentifier("mvp.recovery.history")
        }
        Section("Escolha da decisão") {
            if let balance = review.preview.projectedBalanceMinor,
               let remaining = review.preview.projectedRemainingDifferenceMinor {
                MvpCheckAmount("Saldo se registrar nova despesa", minor: balance)
                MvpCheckAmount("Divergência se registrar nova despesa", minor: remaining, showSign: true)
            }
            TextField("Como você identificou a despesa?", text: $evidence, axis: .vertical)
                .lineLimit(2...5)
                .accessibilityIdentifier("mvp.recovery.evidence")
            if let selected {
                LabeledContent("Lançamento escolhido") {
                    MvpRecoveryMovementRow(movement: selected, zone: zone)
                }
                Button("Revisar vínculo") { Task { await reviewDecision(.link) } }
                    .disabled(!canConfirm)
                    .accessibilityIdentifier("mvp.recovery.reviewLink")
            }
            if review.preview.existingRecovery?.checkId == entry.id,
               review.preview.existingRecovery?.action == "create" {
                Button("Revisar referência existente") { Task { await reviewDecision(.create) } }
                    .disabled(!canConfirm)
            } else if review.preview.existingRecovery == nil {
                Button("Revisar despesa distinta") { Task { await reviewDecision(.create) } }
                    .disabled(!canConfirm || review.preview.projectedRemainingDifferenceMinor == nil)
                    .accessibilityIdentifier("mvp.recovery.reviewCreate")
            }
        }
    }

    @ViewBuilder
    private func finalReviewSections(_ review: FinalReview) -> some View {
        let returnsOriginal = review.preview.existingRecovery?.checkId == entry.id
        Section("Despesa informada") {
            recoveryInputSummary(review.input)
        }
        if let movement = review.movement {
            Section("Movimentação escolhida") {
                MvpRecoveryMovementRow(movement: movement, zone: zone)
                Text("O vínculo não cria outra movimentação e não altera o saldo.")
            }
        }
        Section("Efeito nesta revisão") {
            if returnsOriginal, let original = review.preview.existingRecovery {
                LabeledContent("Despesa da referência", value: original.transactionId.uuidString)
                Text("A referência identifica um registro existente. O saldo e a divergência permanecem iguais.")
            }
            if returnsOriginal || review.movement != nil {
                MvpCheckAmount("Saldo atual", minor: review.preview.balanceMinor)
                MvpCheckAmount("Divergência restante no corte", minor: review.preview.remainingDifferenceMinor, showSign: true)
            } else {
                MvpCheckAmount("Saldo após a despesa", minor: review.preview.projectedBalanceMinor)
                MvpCheckAmount("Divergência após a despesa", minor: review.preview.projectedRemainingDifferenceMinor, showSign: true)
            }
        }
        Section("Evidência declarada") {
            Text(review.evidence)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        Section("Confirmação explícita") {
            Text("Revisão da conta: \(review.preview.revision)")
                .font(.footnote)
            Button("Editar dados e evidência") {
                finalReview = nil
                error = nil
            }
            Button(returnsOriginal ? "Confirmar referência" : review.action == .link ? "Confirmar vínculo" : "Confirmar despesa distinta") {
                Task { await confirm(review.action) }
            }
            .disabled(!canConfirm || review.preview.previewToken == nil || model.busy)
            .accessibilityIdentifier("mvp.recovery.confirm")
        }
    }

    @ViewBuilder
    private func recoveryInputSummary(_ input: MvpRecoveryInput) -> some View {
        MvpCheckAmount("Valor informado", minor: input.amountMinor)
        if let instant = input.occurredAt {
            LabeledContent("Ocorrência informada") {
                VStack(alignment: .leading) {
                    Text(instant, format: .dateTime.day().month().year().hour().minute().second())
                    Text(MvpRecoveryTime.offset(instant, in: zone))
                        .font(.caption)
                }
                .environment(\.timeZone, zone)
            }
        } else {
            LabeledContent("Ocorrência informada", value: String(localized: "Dia \(MvpRecoveryTime.occurrenceDayLabel(input.day, in: zone)), sem hora informada"))
        }
        if let description = input.description {
            LabeledContent("Descrição informada", value: description)
        }
        if let source = input.externalSource, let reference = input.externalReference {
            LabeledContent("Referência externa", value: "\(source) · \(reference)")
        }
    }

    private var canConfirm: Bool {
        model.canWrite && !loading && !model.busy &&
            !evidence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && evidence.count <= 1000
    }

    private func loadPreview() async {
        guard !loading else { return }
        error = nil
        guard let minor = MvpAccountViewModel.parseMinor(amount), (1...999_999_999).contains(minor) else {
            error = String(localized: "Informe um valor positivo em reais com até duas casas decimais.")
            return
        }
        let clock = time.trimmingCharacters(in: .whitespacesAndNewlines)
        let instants = MvpRecoveryTime.instants(for: clock, on: day, in: zone)
        let instant = instants.count == 1 ? instants.first : repeatedInstant
        guard clock.isEmpty || instant != nil else {
            error = instants.isEmpty
                ? String(localized: "Confira a hora informada para esse dia.")
                : String(localized: "Escolha qual ocorrência da hora você identificou.")
            return
        }
        let source = externalSource.trimmingCharacters(in: .whitespacesAndNewlines)
        let reference = externalReference.trimmingCharacters(in: .whitespacesAndNewlines)
        guard source.isEmpty == reference.isEmpty else {
            error = String(localized: "Informe a origem e o identificador externo juntos.")
            return
        }
        let input = MvpRecoveryInput(
            accountId: entry.receipt.accountId, checkId: entry.id, amountMinor: String(minor),
            day: MvpRecoveryTime.day(day, in: zone), occurredAt: instant, description: description.isEmpty ? nil : description,
            externalSource: source.isEmpty ? nil : source, externalReference: reference.isEmpty ? nil : reference
        )
        loading = true
        defer { loading = false }
        do {
            let preview = try await model.previewRecovery(MvpRecoveryPreviewRequest(input: input))
            review = Review(input: input, preview: preview)
            finalReview = nil
            selected = nil
        } catch is CancellationError {
            return
        } catch APIError.badRequest {
            error = String(localized: "Confira os dados e, se informada, a origem da referência externa.")
        } catch {
            self.error = String(localized: "Não foi possível consultar possíveis lançamentos. Tente novamente.")
        }
    }

    private func reviewDecision(_ action: MvpRecoveryConfirmation.Action) async {
        guard let review, canConfirm else { return }
        if action == .link && selected == nil {
            error = String(localized: "Escolha uma movimentação para vincular.")
            return
        }
        loading = true
        error = nil
        defer { loading = false }
        do {
            let evidence = evidence.trimmingCharacters(in: .whitespacesAndNewlines)
            let preview = try await model.previewRecovery(MvpRecoveryPreviewRequest(
                input: review.input,
                action: action,
                transactionId: action == .link ? selected?.id : nil,
                evidence: evidence
            ))
            guard let previewToken = preview.previewToken, !previewToken.isEmpty else {
                error = String(localized: "A decisão deixou de ser elegível nesta revisão. Atualize a consulta antes de continuar.")
                self.review = nil
                selected = nil
                return
            }
            let movement = preview.selectedMovement.map { candidate in
                Movement(id: candidate.id, amount: candidate.amountMinor, description: candidate.description,
                         instant: candidate.occurredAt?.date, day: candidate.occurrenceDay)
            }
            guard action != .link || movement?.id == selected?.id else {
                error = String(localized: "A movimentação mudou. Escolha novamente e revise os dados atualizados.")
                self.review = nil
                selected = nil
                return
            }
            finalReview = FinalReview(input: review.input, preview: preview, action: action,
                                      movement: movement, evidence: evidence)
        } catch is CancellationError {
            return
        } catch APIError.mvpConflict(code: "MOVEMENT_INELIGIBLE") {
            error = String(localized: "A movimentação não pode mais ser vinculada a esta conferência. Consulte o histórico atualizado.")
            self.review = nil
            selected = nil
        } catch APIError.mvpConflict(code: "EXTERNAL_REFERENCE_CONFLICT") {
            error = String(localized: "A referência identifica outra despesa ou conferência. Revise os dados informados.")
            self.review = nil
            selected = nil
        } catch {
            self.error = String(localized: "Não foi possível revisar esta decisão. Atualize os dados e tente novamente.")
        }
    }

    private func confirm(_ action: MvpRecoveryConfirmation.Action) async {
        guard let review = finalReview, canConfirm, let previewToken = review.preview.previewToken else { return }
        error = nil
        await model.confirmRecovery(MvpRecoveryConfirmation(
            input: review.input, expectedRevision: review.preview.revision, action: action,
            transactionId: action == .link ? review.movement?.id : nil,
            evidence: review.evidence, previewToken: previewToken
        ))
        if let confirmed = model.recoveryReceipt, confirmed.checkId == entry.id {
            receipt = confirmed
            return
        }
        guard !model.hasPendingRecovery else { return }
        error = model.message
        self.review = nil
        finalReview = nil
        selected = nil
    }

    private func dateMessage(_ status: MvpRecoveryPreview.DateStatus) -> String? {
        switch status {
        case .eligible: nil
        case .timeRequired: String(localized: "A hora pode mudar a cobertura ou o saldo em uma conferência. Informe a hora ou adie a decisão.")
        case .outsideCoverage: String(localized: "A data informada está fora da cobertura da conta.")
        case .afterCheck: String(localized: "A despesa precisa ter ocorrido até o corte desta conferência.")
        }
    }
}

private struct MvpRecoveryMovementRow: View {
    let movement: MvpRecoveryView.Movement
    let zone: TimeZone

    var body: some View {
        VStack(alignment: .leading) {
            Text(movement.title)
            Text(MvpAccountViewModel.money(movement.amount)).monospacedDigit()
            Text(movement.occurrence(in: zone))
        }
        .accessibilityElement(children: .combine)
    }
}

private struct MvpRecoveryHistory: View {
    let model: MvpAccountViewModel
    let accountID: UUID
    let revision: String
    let reference: Date
    let zone: TimeZone
    let select: (MvpRecoveryView.Movement) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var entries: [MvpHistoryEntry] = []
    @State private var cursor: String?
    @State private var loading = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                ForEach(entries) { entry in
                    let movement = MvpRecoveryView.Movement(id: entry.id, amount: entry.amountMinor,
                                                            description: entry.description, instant: entry.occurredAt?.date,
                                                            day: entry.occurrenceDay)
                    Button { select(movement) } label: {
                        MvpRecoveryMovementRow(movement: movement, zone: zone)
                    }
                    .accessibilityIdentifier("mvp.recovery.historyMovement")
                }
                if loading { ProgressView("Consultando histórico…") }
                if let error { Text(error) }
                if !loading && (cursor != nil || error != nil) {
                    Button(error == nil ? "Carregar mais lançamentos" : "Tentar consultar novamente") {
                        Task { await load() }
                    }
                } else if !loading && entries.isEmpty {
                    Text("Nenhuma despesa no histórico para o corte da conferência.")
                }
            }
            .privacySensitive()
            .navigationTitle("Histórico de despesas")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Fechar") { dismiss() } }
            }
            .task { await load() }
        }
    }

    private func load() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let page = try await model.loadRecoveryHistory(accountID: accountID, cursor: cursor, revision: revision)
            let referenceDay = MvpRecoveryTime.day(reference, in: zone)
            entries += page.entries.filter { entry in
                guard entry.type == .expense, entry.auditAction != "invalidate", entry.coverage == .covered else { return false }
                if let occurredAt = entry.occurredAt { return occurredAt.date <= reference }
                return entry.occurrenceDay.map { $0 <= referenceDay } ?? false
            }
            cursor = page.nextCursor
            error = nil
        } catch is CancellationError {
            return
        } catch APIError.mvpConflict(code: "STALE_REVISION") {
            error = String(localized: "O histórico mudou. Feche esta tela e busque os lançamentos novamente.")
        } catch {
            self.error = String(localized: "Não foi possível consultar o histórico.")
        }
    }
}
