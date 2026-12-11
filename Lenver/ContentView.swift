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
    let authenticationSession: AuthenticationSession
    let mvpIntentStore: MvpIntentStore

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
                    AuthenticationView(viewModel: authenticationViewModel, identityService: identityService)
                }
            }
        }
        .concealWhenInactive()
        .task {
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
            await authenticationViewModel.restore()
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
        .onChange(of: authenticationViewModel.state) { _, state in
            if state != .authenticated { showsIdentity = false }
            if state == .unauthenticated {
                Task { await restorePendingDeletionStatus() }
            }
        }
    }

    private var authenticatedContent: some View {
        Group {
            if let mvpAccountService {
                MvpAccountView(
                    service: mvpAccountService, session: authenticationSession,
                    store: mvpIntentStore,
                    auditIdentity: {
                        (authenticationViewModel.identityStatus?.authMethod, authenticationViewModel.appleAuthorizationAvailable)
                    },
                    onSignOut: signOut,
                    onOpenIdentity: identityService == nil ? nil : { showsIdentity = true }
                )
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
