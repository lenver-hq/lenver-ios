import AuthenticationServices
import SwiftUI

struct MvpMovementAuditView: View {
    let model: MvpAccountViewModel
    let entry: MvpHistoryEntry
    let accountID: UUID
    let base: MvpAccountSummary.Base?
    let allowsAudit: Bool
    let zone: TimeZone
    @State private var versions: [MvpMovementVersion] = []
    @State private var unavailable = false

    var body: some View {
        Form {
            Section("Movimentação") {
                Text(entry.id.uuidString)
                    .font(.footnote.monospaced())
                    .textSelection(.enabled)
                    .accessibilityIdentifier("mvp.history.canonicalID")
                MvpCheckAmount(entry.type == .income ? "Receita" : "Despesa", minor: entry.amountMinor)
                if let day = entry.occurrenceDay {
                    Text("Dia \(day), sem hora informada")
                } else if let occurredAt = entry.occurredAt {
                    Text(timestamp(occurredAt.date))
                }
                if let description = entry.description { Text(description) }
                Text("Registrado em \(timestamp(entry.createdAt.date))")
                    .accessibilityIdentifier("mvp.movementAudit.recordedAt")
                if entry.auditAction == "invalidate" { Text("Invalidado, sem efeito no saldo") }
                if entry.auditAction == "correct" { Text("Corrigido") }
            }
            Section("Versões do lançamento") {
                if unavailable {
                    Text("Não foi possível consultar as versões.")
                    Button("Tentar novamente", action: { Task { await load() } })
                } else if versions.isEmpty {
                    ProgressView("Consultando versões…")
                }
                ForEach(versions) { version in
                    Section {
                        MvpCheckAmount("Amount", minor: version.amountMinor)
                        if let description = version.description { Text(description) }
                        if let day = version.occurrenceDay {
                            Text("Dia \(day), sem hora informada")
                        } else if let occurredAt = version.occurredAt {
                            Text(timestamp(occurredAt.date))
                        }
                        if let reason = version.reason { Text("Motivo: \(reason)") }
                        Text(LocalizedStringKey(model.isCurrentPrincipal(version.authorId) ? "You" : "Another account user"))
                        Text(timestamp(version.createdAt.date))
                    } header: {
                        Text(version.title)
                            .accessibilityIdentifier("mvp.movementAudit.versionTitle")
                    }
                }
            }
            if allowsAudit, let base {
                Section("Revisão auditada") {
                    if entry.auditAction != "invalidate" {
                        NavigationLink("Corrigir lançamento") {
                            MvpAuditView(model: model, accountID: accountID, action: .correct,
                                         movement: entry, base: base, coverageStart: base.coverageStart.date, zone: zone)
                        }
                        .accessibilityIdentifier("mvp.audit.correct")
                        NavigationLink("Invalidar lançamento") {
                            MvpAuditView(model: model, accountID: accountID, action: .invalidate,
                                         movement: entry, base: base, coverageStart: base.coverageStart.date, zone: zone)
                        }
                        .accessibilityIdentifier("mvp.audit.invalidate")
                        if entry.occurrenceDay != nil {
                            NavigationLink("Informar horário do lançamento") {
                                MvpAuditView(model: model, accountID: accountID, action: .refineOccurrence,
                                             movement: entry, base: base, coverageStart: base.coverageStart.date, zone: zone)
                            }
                            .accessibilityIdentifier("mvp.audit.refineOccurrence")
                        }
                    }
                }
            }
        }
        .privacySensitive()
        .environment(\.timeZone, zone)
        .navigationTitle("Lançamento")
        .task(id: model.auditReceipt?.id) { await load() }
    }

    private func timestamp(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(
            date: .abbreviated, time: .standard, locale: LenverLocale.selected, timeZone: zone
        ))
    }

    private func load() async {
        do {
            versions = try await model.loadMovementVersions(accountID: accountID, movementID: entry.id)
            unavailable = false
        } catch is CancellationError {
            return
        } catch {
            unavailable = true
        }
    }
}

struct MvpAuditView: View {
    let model: MvpAccountViewModel
    let accountID: UUID
    let action: MvpAuditInput.Action
    var movement: MvpHistoryEntry?
    var check: MvpCheckEntry?
    var attribution: MvpAttributionRecord?
    var base: MvpAccountSummary.Base?
    var coverageChange: MvpAuditPreview.CoverageChange?
    let coverageStart: Date
    let zone: TimeZone

    @Environment(\.dismiss) private var dismiss
    @State private var reason = ""
    @State private var evidence = ""
    @State private var amount = ""
    @State private var description = ""
    @State private var editDescription = false
    @State private var editDate = false
    @State private var date = Date.now
    @State private var utcTime = ""
    @State private var localTime = ""
    @State private var repeatedInstant: Date?
    @State private var confirmation: MvpAuditConfirmation?
    @State private var auditReceipt: MvpAuditReceipt?
    @State private var reviewing = false
    @State private var password = ""
    @State private var appleProvider = AppleAuthorizationProvider()
    @State private var error: String?

    private var isRefining: Bool { action == .refineOccurrence }
    private var utc: TimeZone { TimeZone(secondsFromGMT: 0) ?? zone }


    var body: some View {
        Form {
            if let auditReceipt {
                Section("Alteração confirmada") {
                    Text(auditReceipt.action.title)
                    LabeledContent("Identificador do recibo") {
                        Text(auditReceipt.id.uuidString)
                            .textSelection(.enabled)
                            .accessibilityIdentifier("mvp.audit.receipt.id")
                    }
                    LabeledContent("Revisão") {
                        Text(auditReceipt.revision).accessibilityIdentifier("mvp.audit.receipt.revision")
                    }
                    LabeledContent("Motivo", value: auditReceipt.reason)
                    Text(auditReceipt.createdAt.date, format: .dateTime.day().month().year().hour().minute().second())
                }
                Button("Done") { dismiss() }
                    .accessibilityIdentifier("mvp.audit.done")
            } else if let confirmation {
                Section("Saldo da conta") {
                    MvpCheckAmount("Saldo atual", minor: confirmation.preview.balanceMinor)
                    MvpCheckAmount("Após confirmar", minor: confirmation.preview.projectedBalanceMinor)
                        .accessibilityIdentifier("mvp.audit.projectedBalance")
                }
                ForEach(confirmation.preview.checks) { impact in
                    Section {
                        Text(impact.referenceAt.date, format: .dateTime.day().month().year().hour().minute())
                        MvpCheckAmount("Divergência original", minor: impact.originalDifferenceMinor, showSign: true)
                        MvpCheckAmount("Resíduo atual", minor: impact.beforeMinor, showSign: true)
                        MvpCheckAmount("Resíduo projetado", minor: impact.afterMinor, showSign: true)
                            .accessibilityIdentifier("mvp.audit.projectedDifference")
                    } header: {
                        Text(action == .replaceCheck ? "Conferência substituta" : "Conferência afetada")
                    }
                }
                if let changes = confirmation.preview.coverageChanges, !changes.isEmpty {
                    Section("Mudanças na cobertura") {
                        ForEach(changes) { change in
                            coverageRow(change)
                        }
                    }
                }
                if confirmation.preview.previewToken == nil {
                    Section {
                        Text("Informe a hora dos lançamentos sinalizados para confirmar esta base. Você pode voltar e suspender o saldo enquanto verifica os horários.")
                        Button("Recalcular prévia") { Task { await review() } }
                            .disabled(reviewing || !model.canWrite)
                    }
                }
                Section("Dados a confirmar") {
                    if action.concernsAttribution {
                        Text("Esta decisão altera somente o vínculo. Saldo e divergência não sofrem efeito monetário.")
                    }
                    if action == .suspendBase {
                        Text("O saldo e as diferenças recalculadas ficam indisponíveis até confirmar a base. Os resultados originais continuam no histórico.")
                    }
                    if action == .correctBase {
                        MvpCheckAmount("Base anterior", minor: confirmation.preview.previousBaseMinor)
                        if let start = confirmation.preview.previousCoverageStart {
                            Text("Início anterior")
                            Text(start.date, format: .dateTime.day().month().year().hour().minute().second().timeZone())
                        }
                        MvpCheckAmount("Nova base", minor: confirmation.preview.proposedBaseMinor)
                        if let start = confirmation.preview.proposedCoverageStart {
                            Text("Novo início")
                            Text(start.date, format: .dateTime.day().month().year().hour().minute().second().timeZone())
                        }
                        Text("Confirme que este valor corresponde ao momento imediatamente anterior ao novo início da cobertura.")
                    }
                    if let amount = confirmation.input.amountMinor ?? confirmation.input.observedMinor {
                        MvpCheckAmount("Novo valor", minor: amount)
                    }
                    if let description = confirmation.input.description {
                        Text(description.isEmpty ? "Remover a descrição" : "Descrição: \(description)")
                    }
                    if let attribution {
                        LabeledContent("Despesa vinculada") {
                            Text(attribution.transactionId.uuidString).textSelection(.enabled)
                        }
                        LabeledContent("Evidência do vínculo original", value: attribution.evidence)
                    }
                    if let evidence = confirmation.input.evidence {
                        LabeledContent("Nova evidência", value: evidence)
                    }
                    if isRefining, let instant = occurrenceInstants.first(where: { $0 == repeatedInstant }) ?? occurrenceInstants.first {
                        Text(instant, format: .dateTime.day().month().year())
                        Text(localTime)
                        Text(MvpRecoveryTime.offset(instant, in: zone))
                    } else if let precise = confirmation.input.coverageStart {
                        LabeledContent("Instante em UTC", value: precise)
                    } else if let date = confirmation.input.occurredAt.flatMap({ try? Date($0, strategy: .iso8601) }) {
                        Text(date, format: .dateTime.day().month().year().hour().minute().second())
                    }
                    Text("Motivo: \(confirmation.input.reason)")
                }
                Section {
                    if confirmation.preview.previewToken != nil {
                        confirmationControl(confirmation)
                    }
                    Button("Editar dados") {
                        password = ""
                        self.confirmation = nil
                    }
                }
                .disabled(!model.canWrite)
            } else {
                fields
                Button("Revisar impacto") { Task { await review() } }
                    .disabled(reviewing || !model.canWrite)
                    .accessibilityIdentifier("mvp.audit.preview")
            }
            if reviewing { ProgressView("Calculando impacto…") }
            if let error { Text(error).accessibilityIdentifier("mvp.audit.error") }
            if model.hasPendingAudit {
                Section {
                    Text(model.message ?? String(localized: "Envio pendente de confirmação."))
                        .accessibilityIdentifier("mvp.audit.pending")
                    if !action.concernsAttribution {
                        Button("Consultar envio") {
                            Task {
                                await model.consultPendingOutcome()
                                if !model.hasPendingAudit, let receipt = model.auditReceipt,
                                   receipt.action == action { auditReceipt = receipt }
                            }
                        }
                        .disabled(model.busy)
                    }
                }
            }
            if model.hasPendingContextualAudit, model.pendingAuditAction == action,
               model.pendingStatus != .closedNoEffect {
                Section("Nova confirmação contextual") {
                    Text("A reapresentação usa os mesmos termos reservados e exige uma nova confirmação da sua identidade.")
                    if model.auditAuthMethod == "apple" && model.auditAppleAvailable {
                        let operationID = appleProvider.operationID
                        SignInWithAppleButton(.continue) { request in
                            do {
                                try appleProvider.configure(request)
                            } catch {
                                self.error = String(localized: "Não foi possível iniciar a confirmação com Apple.")
                            }
                        } onCompletion: { result in
                            appleProvider.complete(result, operationID: operationID)
                            Task {
                                do {
                                    let authorization = try await appleProvider.authorization()
                                    let completed = await model.resubmitPendingAudit(credential: .apple(authorization))
                                    if completed { auditReceipt = model.auditReceipt }
                                    else { self.error = model.message }
                                } catch is CancellationError {
                                    return
                                } catch {
                                    self.error = String(localized: "Não foi possível verificar sua identidade. Nenhuma alteração foi enviada nesta tentativa.")
                                }
                            }
                        }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("mvp.audit.resubmit.apple")
                    } else if model.auditAuthMethod == "password" {
                        SecureField("Senha atual do Lenver", text: $password)
                            .textContentType(.password)
                        Button("Reapresentar envio") {
                            let credential = MvpAuditCredential.password(password)
                            password = ""
                            Task {
                                let completed = await model.resubmitPendingAudit(credential: credential)
                                if completed { auditReceipt = model.auditReceipt }
                                else { self.error = model.message }
                            }
                        }
                        .disabled(password.isEmpty || model.busy)
                        .accessibilityIdentifier("mvp.audit.resubmit")
                    } else {
                        Text("Não foi possível obter um método de confirmação para esta sessão.")
                    }
                }
            }
        }
        .privacySensitive()
        .environment(\.timeZone, zone)
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle(action.title)
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: error) { _, error in
            if let error { AccessibilityNotification.Announcement(error).post() }
        }
        .onDisappear {
            password = ""
            appleProvider.cancel(operationID: appleProvider.operationID)
            guard let auditReceipt, auditReceipt.action.concernsAttribution else { return }
            Task { await model.finishAttributionReview(auditReceipt) }
        }
        .onAppear {
            if !editDate {
                date = base?.coverageStart.date ?? check?.receipt.referenceAt.date ?? movement?.occurredAt?.date
                    ?? coverageChange?.occurredAt?.date ?? .now
            }
        }
    }

    private var fields: some View {
        Section {
            if let original = movement?.amountMinor ?? check?.receipt.observedMinor {
                MvpCheckAmount("Valor registrado", minor: original)
            }
            if action == .correctBase {
                MvpCheckAmount("Base registrada", minor: base?.baseMinor)
                TextField("Saldo imediatamente anterior ao início", text: $amount)
                    .keyboardType(.numbersAndPunctuation)
                    .accessibilityIdentifier("mvp.audit.amount")
                Toggle("Alterar início da cobertura", isOn: $editDate)
                if editDate { instantPicker }
            } else if isRefining {
                if let day = movement?.occurrenceDay ?? coverageChange?.occurrenceDay {
                    Text("Dia registrado: \(MvpRecoveryTime.occurrenceDayLabel(day, in: zone)).")
                }
                Text("Informe o horário que você verificou para este lançamento.")
                TextField("Hora verificada (HH:mm:ss)", text: $localTime)
                    .keyboardType(.numbersAndPunctuation)
                    .accessibilityIdentifier("mvp.audit.instantTime")
                    .onChange(of: localTime) { repeatedInstant = nil }
                if occurrenceInstants.count > 1 {
                    Picker("A hora ocorreu duas vezes neste dia", selection: $repeatedInstant) {
                        Text("Escolha o fuso da hora").tag(nil as Date?)
                        ForEach(occurrenceInstants, id: \.self) { instant in
                            Text(MvpRecoveryTime.offset(instant, in: zone)).tag(Optional(instant))
                        }
                    }
                    .pickerStyle(.inline)
                }
            } else if action.concernsAttribution {
                if let attribution {
                    LabeledContent("Despesa vinculada") {
                        Text(attribution.transactionId.uuidString).textSelection(.enabled)
                    }
                    LabeledContent("Evidência original", value: attribution.evidence)
                }
                if action == .restoreAttribution {
                    TextField("Evidência renovada", text: $evidence, axis: .vertical)
                        .accessibilityIdentifier("mvp.audit.evidence")
                }
            } else if !action.concernsBase && action != .invalidate {
                TextField(action == .replaceCheck ? "Valor informado correto" : "Novo valor (opcional)", text: $amount)
                    .keyboardType(action == .replaceCheck ? .numbersAndPunctuation : .decimalPad)
                    .accessibilityIdentifier("mvp.audit.amount")
                if action == .correct {
                    Toggle("Alterar descrição", isOn: $editDescription)
                    if editDescription { TextField("Nova descrição", text: $description) }
                }
                Toggle(action == .replaceCheck ? "Alterar data e hora do corte" : "Alterar data e hora da ocorrência",
                       isOn: $editDate)
                if editDate {
                    DatePicker("Data e hora", selection: $date, in: coverageStart...max(coverageStart, .now))
                }
            }
            TextField("Motivo", text: $reason, axis: .vertical)
                .accessibilityIdentifier("mvp.audit.reason")
        }
    }

    private var instantPicker: some View {
        Group {
            DatePicker("Data em UTC", selection: $date, in: ...Date.now, displayedComponents: .date)
                .environment(\.timeZone, utc)
                .accessibilityIdentifier("mvp.audit.instantDay")
            TextField("Hora em UTC (HH:mm:ss)", text: $utcTime)
                .keyboardType(.numbersAndPunctuation)
                .accessibilityIdentifier("mvp.audit.instantTime")
            Text("Se necessário, use ponto e até seis casas para a fração de segundo.")
        }
    }

    private var occurrenceInstants: [Date] {
        let clock = localTime.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        guard let time = clock.first,
              localTime.wholeMatch(of: #/(?:[01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9](?:\.[0-9]{1,6})?/#) != nil,
              let recordedDay = movement?.occurrenceDay ?? coverageChange?.occurrenceDay else { return [] }
        let parts = recordedDay.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return [] }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        guard let day = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
              MvpRecoveryTime.day(day, in: zone) == recordedDay else { return [] }
        return MvpRecoveryTime.instants(for: String(time), on: day, in: zone)
    }

    @ViewBuilder
    private func confirmationControl(_ confirmation: MvpAuditConfirmation) -> some View {
        if action.needsContextualProof && model.auditAuthMethod == "apple" && model.auditAppleAvailable {
            let operationID = appleProvider.operationID
            SignInWithAppleButton(.continue) { request in
                do {
                    try appleProvider.configure(request)
                } catch {
                    self.error = String(localized: "Não foi possível iniciar a confirmação com Apple.")
                }
            } onCompletion: { result in
                appleProvider.complete(result, operationID: operationID)
                Task {
                    do {
                        let authorization = try await appleProvider.authorization()
                        await submit(confirmation, credential: .apple(authorization))
                    } catch is CancellationError {
                        return
                    } catch {
                        self.error = String(localized: "Não foi possível verificar sua identidade. Nenhuma alteração foi enviada nesta tentativa.")
                    }
                }
            }
            .frame(minHeight: 44)
            .accessibilityIdentifier("mvp.audit.confirm.apple")
        } else if !action.needsContextualProof || model.auditAuthMethod == "password" {
            if action.needsContextualProof {
                SecureField("Senha atual do Lenver", text: $password)
                    .textContentType(.password)
                    .accessibilityIdentifier("mvp.audit.password")
            }
            Button(action.concernsAttribution ? action.title : String(localized: "Confirmar"),
                   role: action == .invalidate ? .destructive : nil) {
                let credential = action.needsContextualProof ? MvpAuditCredential.password(password) : nil
                password = ""
                Task { await submit(confirmation, credential: credential) }
            }
            .disabled(action.needsContextualProof && password.isEmpty)
            .accessibilityIdentifier("mvp.audit.confirm")
        } else {
            Text("Não foi possível obter um método de confirmação para esta sessão.")
        }
    }

    private func submit(_ confirmation: MvpAuditConfirmation, credential: MvpAuditCredential?) async {
        error = nil
        if await model.confirmAudit(confirmation, credential: credential) {
            auditReceipt = model.auditReceipt
        } else if !model.hasPendingAudit {
            self.confirmation = nil
            error = model.message
        }
    }

    @ViewBuilder
    private func coverageRow(_ change: MvpAuditPreview.CoverageChange) -> some View {
        VStack(alignment: .leading) {
            Text(change.description ?? "Lançamento")
            if let day = change.occurrenceDay {
                Text("Dia \(MvpRecoveryTime.occurrenceDayLabel(day, in: zone)), sem hora informada")
            } else if let instant = change.occurredAt {
                Text(instant.date, format: .dateTime.day().month().year().hour().minute().second().timeZone())
            }
            switch change.after {
            case "ambiguous":
                Text("Hora necessária para definir a cobertura")
            case "before_base":
                Text("Passará a ficar antes da base")
            default:
                Text("Passará a entrar na cobertura")
            }
        }
        .accessibilityElement(children: .combine)
        if change.after == "ambiguous" {
            let subject = change.description
                ?? change.occurrenceDay.map { MvpRecoveryTime.occurrenceDayLabel($0, in: zone) }
                ?? String(localized: "Lançamento")
            NavigationLink {
                MvpAuditView(model: model, accountID: accountID, action: .refineOccurrence,
                             coverageChange: change, coverageStart: coverageStart, zone: zone)
            } label: {
                Text("Informar hora: \(subject)")
            }
            .disabled(!model.canWrite)
        }
    }

    private func review() async {
        error = nil
        confirmation = nil
        let note = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        let target = action.concernsBase ? accountID : (movement?.id ?? check?.id ?? attribution?.id ?? coverageChange?.id)
        guard !note.isEmpty, let target else {
            error = String(localized: "Informe o motivo da alteração.")
            return
        }
        let parsed = MvpAccountViewModel.parseMinor(amount)
        let freshEvidence = evidence.trimmingCharacters(in: .whitespacesAndNewlines)
        if action == .restoreAttribution && freshEvidence.isEmpty {
            error = String(localized: "Informe evidência nova para restaurar a atribuição.")
            return
        }
        if (action == .replaceCheck || action == .correctBase || !amount.isEmpty) && parsed == nil {
            error = String(localized: "Informe um valor com até duas casas decimais.")
            return
        }
        if action == .correct, let parsed, !(1...999_999_999).contains(parsed) {
            error = String(localized: "O lançamento deve ter valor positivo dentro do limite.")
            return
        }
        var input = MvpAuditInput(accountId: accountID, targetId: target, action: action, reason: note)
        var time = editDate ? date.ISO8601Format() : nil
        if isRefining {
            let instants = occurrenceInstants
            guard let instant = instants.count == 1 ? instants.first : repeatedInstant,
                  instants.contains(instant) else {
                error = instants.isEmpty
                    ? String(localized: "Informe uma hora válida no dia registrado, no fuso da conta.")
                    : String(localized: "Escolha o fuso da hora.")
                return
            }
            let fraction = localTime.firstIndex(of: ".").map { String(localTime[$0...]) } ?? ""
            time = String(instant.ISO8601Format().dropLast()) + fraction + "Z"
        } else if editDate && action == .correctBase {
            guard utcTime.wholeMatch(of: #/(?:[01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9](?:\.[0-9]{1,6})?/#) != nil else {
                error = String(localized: "Informe a hora UTC no formato HH:mm:ss.")
                return
            }
            time = "\(MvpRecoveryTime.day(date, in: utc))T\(utcTime)Z"
        }
        switch action {
        case .correct:
            input.amountMinor = parsed.map(String.init)
            input.description = editDescription ? description : nil
            input.occurredAt = time
        case .invalidate, .suspendBase, .withdrawAttribution: break
        case .correctBase:
            input.baseMinor = parsed.map(String.init)
            input.coverageStart = time
        case .refineOccurrence:
            input.occurredAt = time
        case .replaceCheck:
            input.observedMinor = parsed.map(String.init)
            input.referenceAt = time ?? check?.receipt.referenceInstant
        case .restoreAttribution:
            input.evidence = freshEvidence
        }
        reviewing = true
        defer { reviewing = false }
        do {
            let preview = try await model.previewAudit(input)
            confirmation = MvpAuditConfirmation(input: input, preview: preview)
        } catch is CancellationError {
            return
        } catch APIError.mvpConflict(code: "OCCURRENCE_TIME_REQUIRED") {
            error = String(localized: "Um lançamento informado só por dia torna esse corte ambíguo. Escolha outro horário.")
        } catch {
            self.error = isRefining
                ? String(localized: "Confira se a hora pertence ao dia registrado e tente novamente.")
                : String(localized: "Não foi possível gerar a prévia. Confira os dados e atualize a conta.")
        }
    }
}
