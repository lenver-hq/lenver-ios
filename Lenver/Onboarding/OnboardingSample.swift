import SwiftUI

struct OnboardingMoneyRow: Identifiable {
    let id: String
    let cents: Int
    var signed = false
}

enum OnboardingSample {
    static let starting = 70_000
    static let transactions = [
        OnboardingMoneyRow(id: "Groceries", cents: -12_000, signed: true),
        OnboardingMoneyRow(id: "Bus pass", cents: -3_500, signed: true),
        OnboardingMoneyRow(id: "Freelance work", cents: 30_000, signed: true),
    ]
    static let calculated = transactions.reduce(starting) { $0 + $1.cents }
    static let reported = 80_000
    static let rows = [
        OnboardingMoneyRow(id: "Calculated balance", cents: calculated),
        OnboardingMoneyRow(id: "Bank statement balance", cents: reported),
        OnboardingMoneyRow(id: "Difference", cents: calculated - reported, signed: true),
    ]
}

struct OnboardingMoneyLine: View {
    let row: OnboardingMoneyRow

    var body: some View {
        let title = Text(LocalizedStringKey(row.id))
        let amount = LenverMoneyText(
            minorUnits: String(row.cents.magnitude),
            sign: row.cents < 0 ? "−" : (row.signed && row.cents > 0 ? "+" : "")
        )
        ViewThatFits(in: .horizontal) {
            HStack {
                title.fixedSize()
                Spacer(minLength: 8)
                amount.fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                title
                amount
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}
