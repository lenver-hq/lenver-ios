import SwiftUI

struct OnboardingWelcomeView: View {
    let signIn: () -> Void
    let explore: () -> Void

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    OnboardingSignature()
                    Spacer(minLength: 0)
                    Text("Understand where your money goes.")
                        .font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                    Text(
                        "See how your transactions change your balance and check it against your bank statement."
                    )
                    .font(.title3)
                    VStack(alignment: .leading, spacing: 12) {
                        Label("Sample balance check", systemImage: "checkmark.circle")
                            .font(.headline)
                        Divider()
                        ForEach(OnboardingSample.rows) { row in
                            OnboardingMoneyLine(row: row)
                        }
                    }
                    .padding(20)
                    .background(OnboardingStyle.sampleSurface, in: .rect(cornerRadius: 20))
                    Spacer(minLength: 0)
                    VStack(spacing: 8) {
                        OnboardingAction(title: "Try Lenver", action: explore)
                            .accessibilityIdentifier("onboarding.explore")
                        Button("Sign in or create an account", action: signIn)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .accessibilityIdentifier("onboarding.direct")
                    }
                }
                .padding(24)
                .frame(maxWidth: 540)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
        }
        .foregroundStyle(OnboardingStyle.ink)
        .background(OnboardingStyle.paper)
        .tint(OnboardingStyle.action)
    }
}

#Preview { OnboardingWelcomeView(signIn: {}, explore: {}) }
