import SwiftUI

struct OnboardingDemoView: View {
    enum Page { case home, transactions, review }
    @State private var page = Page.home
    @State private var confirmed = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .largeTitle) private var balanceSize = 54
    let start: () -> Void
    let exit: () -> Void

    var body: some View {
        TabView(selection: $page) {
            Tab("Home", systemImage: "house", value: Page.home) {
                screen("Home") {
                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Calculated balance").font(.headline)
                            LenverMoneyText(
                                minorUnits: String(OnboardingSample.calculated),
                                sign: "",
                                font: typeSize.isAccessibilitySize
                                    ? .title2.bold() : .system(size: balanceSize, weight: .semibold)
                            )
                            .accessibilityIdentifier("onboarding.balance")
                            Text("May 12 · 6 PM · São Paulo").font(.subheadline)
                        }
                        .foregroundStyle(OnboardingStyle.ink)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 16, trailing: 16))
                        OnboardingAction(title: confirmed ? "View balance check" : "Check balance")
                        {
                            page = .review
                        }
                        .accessibilityIdentifier("onboarding.check")
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                    }
                    Section("Recent transactions") {
                        ForEach(OnboardingSample.transactions.prefix(2)) {
                            OnboardingMoneyLine(row: $0)
                        }
                        Button("All transactions") { page = .transactions }
                            .accessibilityIdentifier("onboarding.all")
                    }
                }
            }
            Tab("Transactions", systemImage: "list.bullet", value: Page.transactions) {
                screen("Transactions") {
                    Section("May 12") {
                        ForEach(OnboardingSample.transactions) { OnboardingMoneyLine(row: $0) }
                    }
                    Section("May 11") {
                        OnboardingMoneyLine(
                            row: OnboardingMoneyRow(
                                id: "Starting balance", cents: OnboardingSample.starting))
                    }
                    Section {
                        OnboardingMoneyLine(row: OnboardingSample.rows[0])
                        Button("Check balance") { page = .review }
                            .accessibilityIdentifier("onboarding.compare")
                    }
                }
            }
            Tab("Review", systemImage: "checkmark.circle", value: Page.review) {
                screen("Balance checks") {
                    Section {
                        ForEach(OnboardingSample.rows) { OnboardingMoneyLine(row: $0) }
                    } header: {
                        Text("May 12 · 6 PM · São Paulo")
                    } footer: {
                        Text(
                            "The calculated balance is higher than the statement. Checking creates no transaction."
                        ).foregroundStyle(OnboardingStyle.ink)
                    }
                    if confirmed {
                        Section {
                            Label("Balance check confirmed", systemImage: "checkmark.circle.fill")
                                .font(.headline).accessibilityIdentifier("onboarding.receipt")
                            Text(
                                "The difference remains open. Look for a missing expense in your statement."
                            )
                            Button("Back to Home") { page = .home }.accessibilityIdentifier(
                                "onboarding.home")
                        }
                    } else {
                        OnboardingAction(title: "Confirm balance check") { confirmed = true }
                            .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                            .accessibilityIdentifier("onboarding.confirm")
                    }
                }
            }
        }
        .tint(OnboardingStyle.action)
    }

    private func screen<Rows: View>(
        _ title: LocalizedStringKey,
        @ViewBuilder rows: () -> Rows
    ) -> some View {
        NavigationStack {
            List {
                rows()
                Section {
                    Button("Start my account", action: start)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .accessibilityIdentifier("onboarding.start")
                }.listRowBackground(Color.clear)
            }
            .scrollContentBackground(.hidden)
            .background(OnboardingStyle.paper)
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Demo mode", systemImage: "eye").font(.headline)
                        .accessibilityIdentifier("onboarding.demo")
                    Text("All data is fictional.").font(.subheadline)
                }
                .foregroundStyle(OnboardingStyle.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(OnboardingStyle.sampleSurface)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Exit", action: exit)
                        .accessibilityLabel("Leave demo")
                        .accessibilityIdentifier("onboarding.exit")
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

#Preview { OnboardingDemoView(start: {}, exit: {}) }
