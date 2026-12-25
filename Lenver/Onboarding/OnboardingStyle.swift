import CoreText
import SwiftUI

enum FirstAccessDestination: String {
    static let storageKey = "firstAccessDestination.v1"

    case welcome
    case demonstration
    case authentication
}

enum OnboardingStyle {
    static let paper = LenverVisualFoundation.Palette.moneySurface
    static let ink = LenverVisualFoundation.Palette.moneyText
    static let action = LenverVisualFoundation.Palette.action
    static let sampleSurface = Color("OnboardingSampleSurface")
}

struct OnboardingSignature: View {
    private static let wordmark: Font = {
        guard let url = Bundle.main.url(forResource: "Manrope", withExtension: "ttf") else {
            return .system(size: 34, weight: .semibold)
        }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        return .custom("Manrope-SemiBold", fixedSize: 34)
    }()

    var body: some View {
        HStack(spacing: 2) {
            Image("OnboardingInflexao").resizable().frame(width: 54, height: 54)
            Text(verbatim: "Lenver").font(Self.wordmark).tracking(-0.44)
        }
        .foregroundStyle(OnboardingStyle.ink)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Lenver")
    }
}

struct OnboardingAction: View {
    let title: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.headline).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 30)
                .foregroundStyle(LenverVisualFoundation.Palette.actionLabel)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
    }
}
