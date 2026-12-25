//
//  ContentView.swift
//  Lenver
//
//  Created by Gabriel Ferrari on 31/07/26.
//

import SwiftUI
import UIKit

struct ContentView: View {
    let authenticationViewModel: AuthenticationViewModel
    let transactionService: TransactionService?
    let identityService: IdentityService?
    let mvpAccountService: MvpAccountService?
    let ofxImportService: OfxImportService?
    let authenticationSession: AuthenticationSession
    let mvpIntentStore: MvpIntentStore

    @AppStorage(FirstAccessDestination.storageKey) private var firstAccessDestination = FirstAccessDestination.welcome
    @State private var canShowFirstAccess = false
    @State private var showsDemoAuthentication = false
    @State private var documentInbox = OfxDocumentInbox()

    @Environment(\.scenePhase) private var scenePhase
    @State private var showsIdentity = false
    @State private var enteredBackground = false
    @State private var identityRefreshID = 0
    @State private var pendingDeletion: AccountDeletionRecord?
    @State private var deletionCheckComplete = false
    @State private var deletionStorageUnavailable = false

    var body: some View {
        Group {
            if !deletionCheckComplete {
                ProgressView("Restoring session…")
            } else if deletionStorageUnavailable {
                ContentUnavailableView("Account status unavailable", systemImage: "lock.fill", description: Text("Protected deletion status could not be read. No financial data is shown."))
            } else if let pendingDeletion, let identityService {
                NavigationStack {
                    AccountDeletionStatusView(
                        service: identityService,
                        mvpIntentStore: mvpIntentStore,
                        record: pendingDeletion
                    ) { _ in self.pendingDeletion = nil }
                }
                .concealWhenInactive()
            } else {
                switch authenticationViewModel.state {
                case .restoring:
                    ProgressView("Restoring session…")
                case .authenticated:
                    if let identityService, authenticationViewModel.identityStatus?.financialAccess != true {
                        IdentityVerificationView(
                            service: identityService, session: authenticationSession, model: authenticationViewModel
                        )
                    } else {
                        authenticatedContent
                    }
                case .unauthenticated, .authenticating, .failure:
                    signedOutContent
                }
            }
        }
        .concealWhenInactive()
        .onOpenURL { url in
            guard let environmentID = ofxImportService?.environmentID else { return }
            let context: OfxDocumentInbox.ReceiptContext
            if let generation = authenticationViewModel.documentSessionGeneration {
                context = .authenticated(OfxDocumentSession(generation: generation, environmentID: environmentID))
            } else if authenticationViewModel.state == .restoring {
                context = .restoring(environmentID: environmentID)
            } else {
                context = .signedOut(environmentID: environmentID)
            }
            documentInbox.receive(url, context: context, session: authenticationSession)
        }
        .alert("Could not import statement", isPresented: Binding(
            get: { documentInbox.errorMessage != nil },
            set: { if !$0 { documentInbox.clearError() } }
        )) {
            Button("OK", role: .cancel) { documentInbox.clearError() }
        } message: {
            Text(documentInbox.errorMessage ?? "")
        }
        .task {
            await Task.detached(priority: .utility) {
                OfxDeliveredFileCleanup.removeAbandonedCopies()
            }.value
            if let identityService {
                do {
                    if let record = try await identityService.deletionStore.load(environment: identityService.environment) {
                        if record.submitted {
                            pendingDeletion = record
                            deletionCheckComplete = true
                            return
                        }
                        try await identityService.deletionStore.remove(requestID: record.requestID)
                    }
                } catch {
                    deletionStorageUnavailable = true
                    deletionCheckComplete = true
                    return
                }
            }
            deletionCheckComplete = true
            if firstAccessDestination == .welcome, await authenticationSession.hasPreviouslySavedSession() {
                firstAccessDestination = .authentication
            }
            await authenticationViewModel.restore()
            canShowFirstAccess = authenticationViewModel.state == .unauthenticated
        }
        .task { await authenticationViewModel.observeSession() }
        .task(id: identityRefreshID) {
            guard identityRefreshID > 0, scenePhase == .active,
                  authenticationViewModel.state == .authenticated else { return }
            await authenticationViewModel.reloadIdentity()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                enteredBackground = true
            } else if phase == .active, enteredBackground {
                enteredBackground = false
                identityRefreshID += 1
            }
        }
        .onChange(of: authenticationViewModel.state) { previous, state in
            if previous == .authenticated && state != .authenticated {
                documentInbox.clear()
            }
            if state == .authenticated {
                firstAccessDestination = .authentication
                canShowFirstAccess = false
                showsDemoAuthentication = false
            } else {
                showsIdentity = false
            }
            if state == .unauthenticated {
                Task { await restorePendingDeletionStatus() }
            }
        }
        .onChange(of: authenticationViewModel.documentSessionGeneration) { previous, generation in
            if let previous, let generation, previous != generation {
                documentInbox.clear()
            }
        }
    }

    @ViewBuilder
    private var signedOutContent: some View {
        if canShowFirstAccess && firstAccessDestination == .demonstration {
            OnboardingDemoView(
                start: { showsDemoAuthentication = true },
                exit: { firstAccessDestination = .authentication }
            )
            .sheet(isPresented: $showsDemoAuthentication) {
                AuthenticationView(
                    viewModel: authenticationViewModel,
                    identityService: identityService,
                    cancelDemoSignIn: cancelDemoSignIn
                )
                // Use the explicit cancellation so an in-flight sign-in keeps its result visible.
                .interactiveDismissDisabled()
            }
        } else if canShowFirstAccess && firstAccessDestination == .welcome
                    && authenticationViewModel.state == .unauthenticated {
            OnboardingWelcomeView(
                signIn: { firstAccessDestination = .authentication },
                explore: { firstAccessDestination = .demonstration }
            )
        } else {
            AuthenticationView(viewModel: authenticationViewModel, identityService: identityService)
        }
    }

    private func cancelDemoSignIn() {
        guard authenticationViewModel.clearCancelledGuestSignIn() else { return }
        showsDemoAuthentication = false
    }

    private var authenticatedContent: some View {
        Group {
            if let mvpAccountService, let ofxImportService,
               let generation = authenticationViewModel.documentSessionGeneration {
                MvpAccountView(
                    service: mvpAccountService, ofxImportService: ofxImportService,
                    session: authenticationSession, store: mvpIntentStore,
                    documentInbox: documentInbox, sessionGeneration: generation,
                    allowsIncomingPresentation: !showsIdentity && !authenticationViewModel.shouldOfferAppleLink,
                    auditIdentity: {
                        (authenticationViewModel.identityStatus?.authMethod, authenticationViewModel.appleAuthorizationAvailable)
                    },
                    onSignOut: signOut,
                    onOpenIdentity: identityService == nil ? nil : { showsIdentity = true }
                )
                .id(generation)
            } else if let transactionService {
                LegacyTransactionSessionView(service: transactionService, signOut: signOut)
            } else {
                identityNavigation(canClose: false)
            }
        }
        .sheet(isPresented: $showsIdentity) { identityNavigation(canClose: true) }
        .sheet(isPresented: Binding(
            get: { authenticationViewModel.shouldOfferAppleLink && !authenticationViewModel.linkFromSecurity && !showsIdentity },
            set: { if !$0 { authenticationViewModel.dismissAppleLinkOffer() } }
        )) {
            AuthenticationView(viewModel: authenticationViewModel)
        }
    }

    @ViewBuilder
    private func identityNavigation(canClose: Bool) -> some View {
        if let identityService {
            NavigationStack {
                UserIdentityView(
                    service: identityService, session: authenticationSession,
                    model: authenticationViewModel, mvpIntentStore: mvpIntentStore
                )
                    .toolbar {
                        if canClose {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Close") { showsIdentity = false }
                            }
                        }
                    }
            }
            .concealWhenInactive()
        }
    }

    private func signOut() {
        documentInbox.clear()
        Task { await authenticationViewModel.logout() }
    }

    @MainActor
    private func restorePendingDeletionStatus() async {
        guard let identityService else { return }
        do {
            if let record = try await identityService.deletionStore.load(environment: identityService.environment), record.submitted {
                pendingDeletion = record
            }
        } catch {
            deletionStorageUnavailable = true
        }
    }
}

private struct LegacyTransactionSessionView: View {
    @State private var model: CreateTransactionViewModel
    let signOut: () -> Void

    init(service: TransactionService, signOut: @escaping () -> Void) {
        _model = State(initialValue: CreateTransactionViewModel(
            service: service, disposableDemoAccountID: DemoConfiguration.disposableTransactionAccountID
        ))
        self.signOut = signOut
    }

    var body: some View {
        CreateTransactionView(viewModel: model, onSignOut: signOut, occurrenceRange: testOccurrenceRange)
    }

    private var testOccurrenceRange: ClosedRange<Date>? {
#if DEBUG
        guard ProcessInfo.processInfo.arguments.contains("-ui-testing-occurrence-date") else { return nil }
        let now = Date.now
        return now.addingTimeInterval(-86_400)...now
#else
        return nil
#endif
    }
}


extension View {
    func concealWhenInactive() -> some View {
        modifier(InactiveSceneCover())
    }
}

private struct InactiveSceneCover: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content.overlay {
            SynchronousPrivacyCover(sceneIsActive: scenePhase == .active)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Lenver")
                .accessibilityAddTraits(.isModal)
                .accessibilityHidden(scenePhase == .active)
                .transaction { $0.disablesAnimations = true }
        }
    }
}

private struct SynchronousPrivacyCover: UIViewRepresentable {
    let sceneIsActive: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        context.coordinator.view = view
        context.coordinator.sceneIsActive = sceneIsActive
        context.coordinator.observeLifecycle()
        context.coordinator.updateVisibility()
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.view = view
        context.coordinator.sceneIsActive = sceneIsActive
        context.coordinator.updateVisibility()
    }

    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) {
        coordinator.stopObserving()
    }

    @MainActor
    final class Coordinator {
        weak var view: UIView?
        private var windowCover: UIView?
        var sceneIsActive = true
        var sceneIsResigningActive = false
        private var observers: [NSObjectProtocol] = []

        func observeLifecycle() {
            let center = NotificationCenter.default
            observers.append(center.addObserver(
                forName: UIScene.willDeactivateNotification, object: nil, queue: nil
            ) { [weak self] notification in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let matches = self.observesScene(notification)
                    guard matches else { return }
                    self.sceneIsResigningActive = true
                    self.updateVisibility()
                }
            })
            observers.append(center.addObserver(
                forName: UIScene.didActivateNotification, object: nil, queue: nil
            ) { [weak self] notification in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let matches = self.observesScene(notification)
                    guard matches else { return }
                    self.sceneIsResigningActive = false
                    self.sceneIsActive = true
                    self.updateVisibility()
                }
            })
        }

        private func observesScene(_ notification: Notification) -> Bool {
            guard let scene = notification.object as? UIScene else { return false }
            return scene === view?.window?.windowScene
        }

        func updateVisibility() {
            let shouldCover = !sceneIsActive || sceneIsResigningActive
            guard let window = view?.window else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if shouldCover {
                let cover = windowCover ?? UIView()
                cover.frame = window.bounds
                cover.backgroundColor = .systemBackground
                cover.isOpaque = true
                cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                cover.accessibilityViewIsModal = true
                if cover.superview !== window {
                    cover.removeFromSuperview()
                    window.addSubview(cover)
                }
                window.bringSubviewToFront(cover)
                windowCover = cover
                window.setNeedsLayout()
                window.layoutIfNeeded()
                cover.layoutIfNeeded()
            } else {
                windowCover?.removeFromSuperview()
                windowCover = nil
            }
            CATransaction.commit()
            if shouldCover { CATransaction.flush() }
        }

        func stopObserving() {
            windowCover?.removeFromSuperview()
            windowCover = nil
            observers.forEach(NotificationCenter.default.removeObserver)
            observers.removeAll()
        }
    }
}
