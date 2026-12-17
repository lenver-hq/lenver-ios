import SwiftUI

struct LenverMoneyText: View {
    let minorUnits: String
    let sign: String
    var font: Font = LenverVisualFoundation.Typography.inlineMoney

    @Environment(\.locale) private var locale

    private var amountText: String {
        guard let amount = LenverMoneyFormatter.formattedAmount(
            fromMinorUnits: minorUnits,
            locale: locale
        ) else {
            return "—"
        }

        return sign + amount
    }

    var body: some View {
        Text(amountText)
            .font(font)
            .foregroundStyle(LenverVisualFoundation.Palette.moneyText)
            .monospacedDigit()
    }
}
