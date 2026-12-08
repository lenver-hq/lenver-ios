import AuthenticationServices
import SwiftUI

func isDefinitiveDeletionRejection(_ error: APIError) -> Bool {
    if case .badRequest = error { return true }
    return false
}

struct AccountDeletionView: View {
private enum Step { case review, appleAuthorization, confirmation, processing, uncertain, rejected }

    let service: IdentityService
    let session: AuthenticationSession
    let model: AuthenticationViewModel
    let mvpIntentStore: MvpIntentStore

    @Environment(\.dismiss) private var dismiss
    @State private var step: Step = .review
    @State private var password = ""
    @State private var record: AccountDeletionRecord?
    @State private var message: String?
    @State private var busy = false
    @State private var confirmsDeletion = false
    @State private var provider: AppleAuthorizationProvider

    init(service: IdentityService, session: AuthenticationSession, model: AuthenticationViewModel, mvpIntentStore: MvpIntentStore) {
        self.service = service
        self.session = session
        self.model = model
        self.mvpIntentStore = mvpIntentStore
        _provider = State(initialValue: AppleAuthorizationProvider(isEnabled: model.appleAuthorizationAvailable))
    }

    var body: some View {
        Form {
            switch step {
            case .review:
                Section("Review deletion") {
                    Text("Deleting your Lenver account permanently removes your account and financial records, ends all sessions, and clears this app’s local account data.")
                    if model.identityStatus?.hasApple == true {
                        Text("Apple sign-in revocation will be processed where applicable.")
                    }
                }
                Section("Reauthenticate") {
                    if model.identityStatus?.authMethod == "apple" {
                        Button("Continue with Apple") { Task { await prepareAppleAuthorization() } }
                            .disabled(busy || !model.appleAuthorizationAvailable)
                        if !model.appleAuthorizationAvailable {
                            Text("Apple sign-in is unavailable in this build.")
                        }
                    } else {
                        SecureField("Current password", text: $password)
                            .textContentType(.password)
                        Button("Continue") { Task { await preparePasswordConfirmation() } }
                            .disabled(busy || password.isEmpty)
                            .accessibilityIdentifier("deletion.reauthenticate")
                    }
                }
            case .appleAuthorization:
                Section("Reauthenticate") {
                    Text("Use the linked Apple Account to confirm your identity.")
                    SignInWithAppleButton(.continue) { request in
                        do {
                            try provider.configure(request)
                            Task { await finishAppleReauthentication() }
                        } catch {
                            message = "Apple reauthentication could not start."
                        }
                    } onCompletion: { result in
                        provider.complete(result, operationID: provider.operationID)
                    }
                    .id(provider.operationID)
                    .signInWithAppleButtonStyle(.black)
                    .frame(height: 44)
                    .disabled(busy)
                }
                Button("Cancel", role: .cancel) { Task { await cancelBeforeConfirmation() } }
                    .accessibilityIdentifier("deletion.cancel")
            case .confirmation:
                Section("Confirm deletion") {
                    Text("This action is permanent. Your sessions will end and applicable Apple revocation will be processed.")
                    Button("Delete account", role: .destructive) { confirmsDeletion = true }
                        .disabled(busy)
                        .accessibilityIdentifier("deletion.confirm")
                    Button("Cancel", role: .cancel) { Task { await cancelBeforeConfirmation() } }
                        .accessibilityIdentifier("deletion.cancel")
                }
            case .processing, .uncertain:
                Section("Request status") {
                    if case .uncertain = step {
                        Text("The response was lost or could not be confirmed. Check the original request before taking another action.")
                    } else {
                        Text("The request was accepted. Check its status while processing continues.")
                    }
                    if let record, let status = record.lastStatus {
                        DeletionStatusSummary(status: status, localCleanupComplete: record.localCleanupComplete)
                    }
                    NavigationLink("Check original request") {
                        if let record {
                            AccountDeletionStatusView(service: service, mvpIntentStore: mvpIntentStore, record: record) { _ in }
                        }
                    }
                }
            case .rejected:
                Section("Request rejected") {
                    Text(message ?? "The deletion request was rejected. Your account remains active.")
                }
                Button("Done") { dismiss() }
            }
            if let message { Text(message).foregroundStyle(.secondary) }
        }
        .disabled(busy)
        .navigationTitle("Delete account")
        .confirmationDialog("Delete your Lenver account permanently?", isPresented: $confirmsDeletion, titleVisibility: .visible) {
            Button("Delete account", role: .destructive) { Task { await submitDeletion() } }
                .accessibilityIdentifier("deletion.submit")
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This action cannot be undone.")
        }
        .onDisappear { provider.cancel(operationID: provider.operationID) }
    }

    @MainActor
    private func preparePasswordConfirmation() async {
        await withBusy {
            do {
                let current = try await protectedRecord()
                let generation = await session.currentGeneration()
                let proofID = try await service.reauthenticateDeletion(
                    requestID: current.requestID, password: password, generation: generation
                )
                password = ""
                await saveProof(proofID, in: current)
            } catch {
                message = "Reauthentication failed. No deletion request was submitted."
            }
        }
    }

    @MainActor
    private func prepareAppleAuthorization() async {
        do {
            _ = try await protectedRecord()
            step = .appleAuthorization
        } catch {
            message = "Protected status could not be saved. No deletion request was submitted."
        }
    }

    @MainActor
    private func finishAppleReauthentication() async {
        guard let current = record else { return }
        do {
            let authorization = try await provider.authorization()
            let generation = await session.currentGeneration()
            let proofID = try await service.reauthenticateDeletion(
                requestID: current.requestID, apple: authorization, generation: generation
            )
            await saveProof(proofID, in: current)
        } catch is CancellationError {
            return
        } catch {
            message = "Reauthentication failed. No deletion request was submitted."
        }
    }

    @MainActor
    private func protectedRecord() async throws -> AccountDeletionRecord {
        if let record { return record }
        let generation = await session.currentGeneration()
        let principalID = try await session.principalID(generation: generation)
        let familyID = try await session.identityReceiptFamily(generation: generation)
        let created = try AccountDeletionRecord.make(
            environment: service.environment, principalID: principalID, familyID: familyID
        )
        try await service.deletionStore.save(created)
        record = created
        return created
    }

    @MainActor
    private func saveProof(_ proofID: UUID, in original: AccountDeletionRecord) async {
        var updated = original
        updated.proofID = proofID
        do {
            try await service.deletionStore.save(updated)
            record = updated
            step = .confirmation
        } catch {
            message = "Protected status could not be updated. No deletion request was submitted."
        }
    }

    @MainActor
    private func cancelBeforeConfirmation() async {
        if let record { try? await service.deletionStore.remove(requestID: record.requestID) }
        record = nil
        password = ""
        message = nil
        step = .review
    }

    @MainActor
    private func submitDeletion() async {
        guard var original = record, original.proofID != nil else { return }
        var transmissionAttempted = false
        await withBusy {
            do {
                original.submitted = true
                try await service.deletionStore.save(original)
                record = original
                transmissionAttempted = true
                let generation = await session.currentGeneration()
                let status = try await service.requestDeletion(original, generation: generation)
                original.lastStatus = status
                try await service.deletionStore.save(original)
                record = original
                step = .processing
                let localCredentialsCleared = await model.accountDeletionAccepted()
                let localDataCleared = await clearLocalAccountData(original)
                original.localCleanupComplete = localDataCleared && localCredentialsCleared
                try? await service.deletionStore.save(original)
                record = original
                if !original.localCleanupComplete {
                    message = "Deletion is accepted. Local account cleanup is still pending."
                }
            } catch let error as APIError where isDefinitiveDeletionRejection(error) {
                if let record { try? await service.deletionStore.remove(requestID: record.requestID) }
                record = nil
                step = .rejected
                message = "The request was rejected. Your account remains active."
            } catch {
                guard transmissionAttempted else {
                    message = "Protected status could not be saved. No deletion request was submitted."
                    return
                }
                step = .uncertain
                let localCredentialsCleared = await model.accountDeletionAccepted()
                let localDataCleared = await clearLocalAccountData(original)
                original.localCleanupComplete = localDataCleared && localCredentialsCleared
                try? await service.deletionStore.save(original)
                record = original
            }
        }
    }

    @MainActor
    private func clearLocalAccountData(_ current: AccountDeletionRecord) async -> Bool {
        var complete = true
        do {
            try await mvpIntentStore.clear(environment: current.environment, principalID: current.principalID)
        } catch {
            complete = false
        }
        do { try await service.methodIntentStore.clear(family: current.familyID) }
        catch { complete = false }
        return complete
    }

    @MainActor
    private func withBusy(_ operation: () async -> Void) async {
        busy = true
        defer { busy = false }
        await operation()
    }

}

struct AccountDeletionStatusView: View {
    let service: IdentityService
    let mvpIntentStore: MvpIntentStore
    @State var record: AccountDeletionRecord
    let onRecordRemoved: (UUID) -> Void
    @State private var message: String?
    @State private var busy = false

    var body: some View {
        Form {
            Section("Request status") {
                if let status = record.lastStatus {
                    DeletionStatusSummary(status: status, localCleanupComplete: record.localCleanupComplete)
                } else {
                    Text("Status is being checked for the original request.")
                }
                if let message { Text(message).foregroundStyle(.secondary) }
                Button("Check status") { Task { await refresh() } }
                    .disabled(busy)
                    .accessibilityIdentifier("deletion.checkStatus")
            }
        }
        .navigationTitle("Deletion status")
        .navigationBarTitleDisplayMode(.inline)
        .task { await refresh() }
        .refreshable { await refresh() }
    }

    @MainActor
    private func refresh() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        if !record.localCleanupComplete, await clearLocalDataFromStores() {
            record.localCleanupComplete = true
            try? await service.deletionStore.save(record)
        }
        do {
            let status = try await service.deletionStatus(record)
            record.lastStatus = status
            try await service.deletionStore.save(record)
            message = nil
        } catch let error as APIError {
            if case .http(statusCode: 403, message: _) = error, record.lastStatus == nil {
                try? await service.deletionStore.remove(requestID: record.requestID)
                onRecordRemoved(record.requestID)
                message = "The deletion request was not accepted. Your account remains active."
            } else {
                message = "The original request status could not be confirmed."
            }
        } catch {
            message = "The original request status could not be confirmed."
        }
    }

    @MainActor
    private func clearLocalDataFromStores() async -> Bool {
        var complete = true
        do { try await mvpIntentStore.clear(environment: record.environment, principalID: record.principalID) }
        catch { complete = false }
        do { try await service.methodIntentStore.clear(family: record.familyID) }
        catch { complete = false }
        return complete
    }
}

private struct DeletionStatusSummary: View {
    let status: AccountDeletionStatus
    let localCleanupComplete: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(LocalizedStringKey(status.status == "completed" ? "Completed" : status.status == "partial" ? "Partially complete" : "In progress"))
                .font(.headline)
            if status.providerStatus == "simulated" {
                Text("Provider revocation was simulated in this local test.")
            }
            if !localCleanupComplete {
                Text("Local account cleanup is still pending.")
            }
            if let errorCode = status.errorCode {
                Text(LocalizedStringKey(errorCode == "database_retry_exhausted" ? "Processing will retry after a database conflict." : "Processing will retry."))
            }
        }
    }
}
