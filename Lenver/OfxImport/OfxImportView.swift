import SwiftUI
import UniformTypeIdentifiers

struct OfxImportView: View {
    private enum Page: Hashable { case preview, review, confirmation, recovery, result }
    private struct ReviewTarget: Identifiable { let id: Int }

    @State private var path: [Page] = []
    @State private var presentsFilePicker = false
    @State private var presentsDiscardConfirmation = false
    @State private var reviewTarget: ReviewTarget?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.locale) private var locale

    private let model: OfxImportViewModel
    private let accountID: UUID?
    private let sessionGeneration: Int
    private let receivedDocument: OfxReceivedDocument?
    init(model: OfxImportViewModel, accountID: UUID?, sessionGeneration: Int, receivedDocument: OfxReceivedDocument? = nil) {
        self.model = model
        self.accountID = accountID
        self.sessionGeneration = sessionGeneration
        self.receivedDocument = receivedDocument
    }

    var body: some View {
        NavigationStack(path: $path) {
            selection
                .navigationDestination(for: Page.self) { page in
                    switch page {
                    case .preview: preview
                    case .review: review
                    case .confirmation: confirmation
                    case .recovery: recovery
                    case .result: result.navigationBarBackButtonHidden()
                    }
                }
        }
        .tint(LenverVisualFoundation.Palette.action)
        .fileImporter(
            isPresented: $presentsFilePicker,
            allowedContentTypes: [UTType(filenameExtension: "ofx") ?? .xml]
        ) { outcome in
            switch outcome {
            case .success(let url):
                guard let accountID else {
                    model.reportFilePickerFailure()
                    return
                }
                Task {
                    await model.importFile(at: url, accountID: accountID, expectedGeneration: sessionGeneration)
                    if model.preview != nil { path = [.preview] }
                }
            case .failure(let error) where (error as? CocoaError)?.code == .userCancelled:
                break
            case .failure:
                model.reportFilePickerFailure()
            }
        }
        .sheet(item: $reviewTarget) { target in
            if let item = model.preview?.items.first(where: { $0.row == target.id }) {
                OfxDuplicateReviewView(item: item, model: model, locale: locale)
            }
        }
        .confirmationDialog(
            "Discard this preview?",
            isPresented: $presentsDiscardConfirmation,
            titleVisibility: .visible
        ) {
            Button("Continue reviewing", role: .cancel) {}
            Button("Discard preview", role: .destructive) {
                model.discardReview()
                path.removeAll()
                dismiss()
            }
        } message: {
            Text("Your decisions for this preview will be discarded.")
        }
        .task {
            guard path.isEmpty else { return }
            if model.hasRecoveredOperation {
                if model.receipt != nil || isClosedWithoutEffect {
                    path = [.result]
                } else {
                    path = [.recovery]
                }
                return
            }
            if let receivedDocument, let accountID {
                await model.importDocument(receivedDocument, accountID: accountID)
                if model.preview != nil, !Task.isCancelled { path = [.preview] }
            }
        }
        .alert("Could not import statement", isPresented: errorAlertBinding) {
            Button("OK", role: .cancel) { model.clearError() }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private var errorAlertBinding: Binding<Bool> {
        Binding(
            get: { model.errorMessage != nil && path.isEmpty },
            set: { if !$0 { model.clearError() } }
        )
    }

    private var isClosedWithoutEffect: Bool {
        if case .closedNoEffect = model.state { return true }
        return false
    }

    private var selection: some View {
        page(title: "Import statement", step: 1) {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Select a statement")
                        .font(.title2.weight(.semibold))
                    Text("Review its movements and possible duplicates before confirming.")
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 8)
            }
            Section {
                Button {
                    presentsFilePicker = true
                } label: {
                    Label("Choose an OFX file", systemImage: "folder")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .accessibilityIdentifier("ofx.selectFile")
                .disabled(model.isBusy)
                if model.isBusy {
                    ProgressView("Reading and reviewing statement…")
                }
            } header: {
                Text("OFX file")
            } footer: {
                Text("The file is read for this review and is not saved by Lenver.")
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Close") { dismiss() }
                    .disabled(model.isBusy || !model.canStartImport)
                    .accessibilityIdentifier("ofx.close")
            }
        }
    }

    private var preview: some View {
        page(title: "Preview", step: 2, actionTitle: "Review import", actionEnabled: model.preview != nil) {
            if let preview = model.preview {
                Section {
                    LabeledContent("File", value: model.fileName)
                    LabeledContent("Account", value: "BRL")
                    LabeledContent("Movements found", value: String(preview.items.count))
                } header: {
                    Text("Selected file")
                }
                Section {
                    ForEach(preview.items) { item in
                        OfxPreviewRow(item: item, referenceZone: preview.referenceZone, locale: locale)
                    }
                } header: {
                    Text("Statement movements")
                } footer: {
                    Text("Possible duplicates require an explicit decision during review.")
                }
            }
        } action: {
            path.append(.review)
        }
        .navigationBarBackButtonHidden(model.isBusy || !model.canStartImport)
        .toolbar { discardToolbar }
    }

    private var review: some View {
        page(title: "Review import", step: 3, actionTitle: "Reserve import", actionEnabled: model.canReserve) {
            Section {
                LabeledContent("Selected to import", value: String(model.selectedCount))
                LabeledContent("Linked to existing", value: String(model.linkedCount))
                LabeledContent("Ignored", value: String(model.ignoredCount))
                LabeledContent("Ineligible", value: String(model.ineligibleCount))
            } header: {
                Text("Review summary")
            }
            Section {
                if let preview = model.preview {
                    ForEach(preview.items) { item in
                        switch item.status {
                        case .eligible:
                            Toggle(isOn: Binding(
                                get: { model.decision(for: item.row)?.action == .import },
                                set: { model.choose(row: item.row, action: $0 ? .import : .ignore) }
                            )) {
                                OfxPreviewRow(item: item, referenceZone: preview.referenceZone, locale: locale)
                            }
                            .accessibilityIdentifier("ofx.row.\(item.row)")
                        case .reviewRequired:
                            VStack(alignment: .leading, spacing: 8) {
                                OfxPreviewRow(item: item, referenceZone: preview.referenceZone, locale: locale)
                                if let decision = model.decision(for: item.row) {
                                    Text(decisionLabel(decision))
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                                Button {
                                    reviewTarget = ReviewTarget(id: item.row)
                                } label: {
                                    Label {
                                        Text(model.decision(for: item.row) == nil
                                             ? LocalizedStringKey("Review possible duplicate")
                                             : LocalizedStringKey("Change decision"))
                                    } icon: {
                                        Image(systemName: "doc.text.magnifyingglass")
                                    }
                                }
                                .accessibilityIdentifier("ofx.reviewDuplicate.\(item.row)")
                            }
                        case .alreadyRegistered, .ineligible:
                            OfxPreviewRow(item: item, referenceZone: preview.referenceZone, locale: locale)
                        }
                    }
                }
            } header: {
                Text("Choose an action for each movement")
            } footer: {
                Text("Compare matching records carefully. Equal values can represent different movements.")
            }
            if let error = model.errorMessage {
                Section { Label(error, systemImage: "exclamationmark.circle") }
                    .foregroundStyle(LenverVisualFoundation.Palette.error)
            }
        } action: {
            await model.reserve()
            routeAfterOperation()
        }
        .navigationBarBackButtonHidden(model.isBusy || !model.canStartImport)
        .toolbar { discardToolbar }
    }

    private var confirmation: some View {
        page(title: "Confirm import", step: nil, actionTitle: "Confirm import", actionEnabled: !model.isBusy) {
            Section {
                Text("Confirm to import the selected movements or link them to existing ones.")
                LabeledContent("To import", value: String(model.selectedCount))
                LabeledContent("To link", value: String(model.linkedCount))
                LabeledContent("To ignore", value: String(model.ignoredCount))
                LabeledContent("Ineligible", value: String(model.ineligibleCount))
            } header: {
                Text("Reserved operation")
            }
            if model.isBusy {
                Section { ProgressView("Confirming import…") }
            }
            if model.canCloseReservation && dynamicTypeSize.isAccessibilitySize {
                Section { cancelReservationButton }
            }
        } action: {
            await model.confirm()
            routeAfterOperation()
        }
        .navigationBarBackButtonHidden()
        .toolbar {
            if model.canCloseReservation && !dynamicTypeSize.isAccessibilitySize {
                ToolbarItem(placement: .topBarTrailing) {
                    cancelReservationButton
                }
            }
        }
    }

    private var cancelReservationButton: some View {
        Button("Cancel reservation", role: .cancel) {
            Task {
                await model.cancelReservation()
                routeAfterOperation()
            }
        }
        .disabled(model.isBusy)
        .accessibilityIdentifier("ofx.cancelReservation")
    }

    private var recovery: some View {
        page(title: "Check pending import", step: nil, actionTitle: "Check again", actionEnabled: !model.isBusy) {
            Section {
                Label("The operation is still being checked.", systemImage: "arrow.trianglehead.2.clockwise.rotate.90")
                    .font(.headline)
                if let message = model.errorMessage {
                    Text(message).foregroundStyle(.secondary)
                } else {
                    Text("Do not start another import for this statement until the result is known.")
                        .foregroundStyle(.secondary)
                }
            }
            if model.canCloseReservation {
                Section {
                    Button("Close original reservation", role: .destructive) {
                        Task {
                            await model.cancelReservation()
                            routeAfterOperation()
                        }
                    }
                } footer: {
                    Text("The server will return the committed result or close the reservation without effect.")
                }
            }
            if model.isBusy { Section { ProgressView("Checking server receipt…") } }
        } action: {
            let found = await model.retryRecovery()
            if !found {
                path.removeAll()
                return
            }
            routeAfterOperation()
        }
        .navigationBarBackButtonHidden()
    }

    private var result: some View {
        page(title: "Import result", step: nil, actionTitle: model.isBusy ? "Finishing…" : "Finish", actionEnabled: !model.isBusy) {
            if let receipt = model.receipt {
                Section {
                    Label("Import confirmed", systemImage: "checkmark.circle.fill")
                        .font(.title2.weight(.semibold))
                    LabeledContent("Receipt ID", value: receipt.id.uuidString)
                        .font(.footnote.monospaced())
                        .textSelection(.enabled)
                    LabeledContent("Imported", value: String(receipt.summary.imported))
                    LabeledContent("Linked", value: String(receipt.summary.linked))
                    LabeledContent("Ignored", value: String(receipt.summary.ignored))
                    LabeledContent("Ineligible", value: String(receipt.summary.ineligible))
                    LabeledContent("Total rows", value: String(receipt.summary.total))
                }
                Section {
                    ForEach(receipt.items) { item in
                        LabeledContent("Row", value: "\(item.row) · \(resultLabel(item))")
                    }
                } header: {
                    Text("Receipt details")
                }
            } else if isClosedWithoutEffect {
                Section {
                    Label("Reservation closed without effect", systemImage: "checkmark.circle")
                        .font(.title2.weight(.semibold))
                    Text("No movements were imported or linked.")
                }
            }
            if let error = model.errorMessage {
                Section { Label(error, systemImage: "exclamationmark.circle") }
                    .foregroundStyle(LenverVisualFoundation.Palette.error)
            }
        } action: {
            if await model.acknowledgeAndFinish() { dismiss() }
            else { routeAfterOperation() }
        }
        .navigationBarBackButtonHidden()
    }

    @ToolbarContentBuilder
    private var discardToolbar: some ToolbarContent {
        if model.canStartImport {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Cancel") {
                    if model.preview == nil { dismiss() }
                    else { presentsDiscardConfirmation = true }
                }
            }
        }
    }

    private func page<Content: View>(
        title: LocalizedStringKey,
        step: Int?,
        actionTitle: LocalizedStringKey? = nil,
        actionEnabled: Bool = true,
        @ViewBuilder content: () -> Content,
        action: @escaping () async -> Void = {}
    ) -> some View {
        List {
            if let step {
                Section {
                    OfxStepHeading(step: step)
                        .listRowBackground(Color.clear)
                }
            }
            content()
            if dynamicTypeSize.isAccessibilitySize, let actionTitle {
                Section { primaryButton(actionTitle, enabled: actionEnabled, action: action) }
                    .listRowBackground(Color.clear)
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !dynamicTypeSize.isAccessibilitySize, let actionTitle {
                primaryButton(actionTitle, enabled: actionEnabled, action: action)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(.regularMaterial)
            }
        }
    }

    private func primaryButton(_ title: LocalizedStringKey, enabled: Bool, action: @escaping () async -> Void) -> some View {
        Button {
            Task { await action() }
        } label: {
            Text(title)
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 36)
                .multilineTextAlignment(.center)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .tint(LenverVisualFoundation.Palette.action)
        .disabled(!enabled)
        .accessibilityIdentifier("ofx.primary")
    }

    private func routeAfterOperation() {
        switch model.state {
        case .reserved:
            if model.operation != nil { path = [.confirmation] }
            else { path = [.recovery] }
        case .committed, .closedNoEffect:
            path = [.result]
        case .outcomeUnresolved:
            path = [.recovery]
        case .reviewing where model.recoveryUnavailable:
            path = [.recovery]
        case .reviewing, .reserving, .confirming, .acknowledged:
            break
        }
    }

    private func decisionLabel(_ decision: OfxImportDecision) -> String {
        switch decision.action {
        case .import: String(localized: "Import as a new movement")
        case .ignore: String(localized: "Ignore without linking")
        case .link: String(localized: "Linked to existing movement")
        }
    }

    private func resultLabel(_ item: OfxImportResultItem) -> String {
        switch item.status {
        case .imported: String(localized: "Imported")
        case .linked: String(localized: "Linked")
        case .ignored:
            item.reason == .alreadyRegistered ? String(localized: "Already imported") : String(localized: "Ignored")
        case .ineligible: reasonLabel(item.reason)
        }
    }

    private func reasonLabel(_ reason: OfxImportResultReason?) -> String {
        switch reason {
        case .alreadyRegistered: String(localized: "Already imported")
        case .userIgnored: String(localized: "Ignored")
        case .unsupportedMovement: String(localized: "Unsupported movement")
        case .insufficientPrecision: String(localized: "Amount precision is not supported")
        case .beforeCoverage: String(localized: "Before account coverage")
        case .futureOccurrence: String(localized: "Future-dated movement")
        case .tooManyCandidates: String(localized: "Too many matching movements")
        case nil: String(localized: "Not eligible")
        }
    }
}

private struct OfxStepHeading: View {
    let step: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 4) {
                Text("Step").font(.subheadline.weight(.semibold))
                Text("\(step) / 3").font(.subheadline.weight(.semibold))
            }
            HStack(spacing: 6) {
                ForEach(1...3, id: \.self) { index in
                    Capsule()
                        .fill(index <= step ? LenverVisualFoundation.Palette.action : Color.secondary.opacity(0.25))
                        .frame(height: 4)
                }
            }
            .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct OfxPreviewRow: View {
    let item: OfxPreviewItem
    let referenceZone: String
    let locale: Locale

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    description.fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 8)
                    amount.fixedSize(horizontal: true, vertical: false)
                }
                VStack(alignment: .leading, spacing: 3) { description; amount }
            }
            if let date = dateText { Text(date).font(.subheadline).foregroundStyle(.secondary) }
            Label(statusText, systemImage: statusSymbol)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(item.status == .reviewRequired ? LenverVisualFoundation.Palette.action : Color.secondary)
            if item.status == .reviewRequired {
                Text("Compare the date, description, and amount with the existing record.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let reason = item.reason {
                Text(reasonText(reason)).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ofx.assessment.\(item.row)")
    }

    private var description: some View {
        Text(item.description ?? String(localized: "Unnamed movement"))
            .font(.body.weight(.semibold))
            .fixedSize(horizontal: false, vertical: true)
    }

    private var amount: some View {
        let value = LenverMoneyFormatter.formattedAmount(fromMinorUnits: String(item.amountMinor.value), locale: locale) ?? "—"
        let sign: String
        switch item.type {
        case .expense: sign = "−"
        case .income: sign = "+"
        case nil: sign = ""
        }
        return Text(sign + value).font(.body.weight(.semibold)).monospacedDigit()
    }

    private var dateText: String? {
        if let timestamp = item.instant { return formatted(timestamp.date, includesTime: true) }
        guard let day = item.day else { return nil }
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = TimeZone(identifier: referenceZone)
        parser.dateFormat = "yyyy-MM-dd"
        guard let date = parser.date(from: day) else { return day }
        return formatted(date, includesTime: false)
    }

    private func formatted(_ date: Date, includesTime: Bool) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = TimeZone(identifier: referenceZone)
        formatter.dateStyle = .medium
        formatter.timeStyle = includesTime ? .short : .none
        return formatter.string(from: date)
    }

    private var statusText: String {
        switch item.status {
        case .eligible: String(localized: "Ready to import")
        case .reviewRequired: String(localized: "Possible duplicate")
        case .alreadyRegistered: String(localized: "Already imported")
        case .ineligible: String(localized: "Not eligible")
        }
    }

    private var statusSymbol: String {
        switch item.status {
        case .eligible: "plus.circle"
        case .reviewRequired: "exclamationmark.circle"
        case .alreadyRegistered: "checkmark.circle"
        case .ineligible: "minus.circle"
        }
    }

    private func reasonText(_ reason: OfxPreviewReason) -> String {
        switch reason {
        case .alreadyRegistered: String(localized: "This file movement is already registered.")
        case .unsupportedMovement: String(localized: "This movement type cannot be imported.")
        case .insufficientPrecision: String(localized: "The amount has unsupported precision.")
        case .beforeCoverage: String(localized: "This movement is before the account coverage period.")
        case .futureOccurrence: String(localized: "This movement is dated in the future.")
        case .tooManyCandidates: String(localized: "There are too many possible matching movements.")
        }
    }
}

private struct OfxDuplicateReviewView: View {
    let item: OfxPreviewItem
    let model: OfxImportViewModel
    let locale: Locale
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    OfxPreviewRow(item: item, referenceZone: model.preview?.referenceZone ?? "America/Sao_Paulo", locale: locale)
                } header: {
                    Text("Statement movement")
                }
                Section {
                    ForEach(item.candidates) { candidate in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(candidate.description ?? String(localized: "Unnamed movement"))
                                .font(.body.weight(.semibold))
                            if let date = candidateDate(candidate) { Text(date).foregroundStyle(.secondary) }
                            Text(candidateAmount(candidate.amountMinor.value)).monospacedDigit()
                            LabeledContent("Existing movement", value: String(candidate.id.uuidString.prefix(8)))
                                .font(.footnote).foregroundStyle(.secondary)
                            Button {
                                model.choose(row: item.row, action: .link, movementID: candidate.id)
                                dismiss()
                            } label: {
                                Label("Link to this movement", systemImage: "link")
                            }
                            .disabled(model.isCandidateLinkedElsewhere(candidate.id, row: item.row))
                            .accessibilityIdentifier("ofx.link.\(item.row).\(candidate.id.uuidString)")
                        }
                    }
                } header: {
                    Text("Compare with existing movements")
                }
                Section {
                    Text("Equal values can represent different movements. Choose a decision after comparing the details.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button {
                        model.choose(row: item.row, action: .import)
                        dismiss()
                    } label: {
                        Label("Import as a separate movement", systemImage: "plus.circle")
                    }
                    .accessibilityIdentifier("ofx.importDistinct.\(item.row)")
                    Button(role: .destructive) {
                        model.choose(row: item.row, action: .ignore)
                        dismiss()
                    } label: {
                        Label("Ignore without linking", systemImage: "minus.circle")
                    }
                    .accessibilityIdentifier("ofx.ignore.\(item.row)")
                }
            }
            .navigationTitle("Review possible duplicate")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .tint(LenverVisualFoundation.Palette.action)
    }

    private func candidateAmount(_ minor: Int64) -> String {
        let value = LenverMoneyFormatter.formattedAmount(fromMinorUnits: String(minor), locale: locale) ?? "—"
        return switch item.type {
        case .expense: "−" + value
        case .income: "+" + value
        case nil: value
        }
    }

    private func candidateDate(_ candidate: OfxPreviewCandidate) -> String? {
        guard let date = candidate.occurredAt?.date else { return candidate.day }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = TimeZone(identifier: model.preview?.referenceZone ?? "America/Sao_Paulo")
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}
