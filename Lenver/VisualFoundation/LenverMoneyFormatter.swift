import Foundation

nonisolated enum LenverMoneyFormatter {
    static func formattedAmount(
        fromMinorUnits minorUnits: String,
        currencyCode: String = "BRL",
        locale: Locale = LenverLocale.selected
    ) -> String? {
        guard let value = Decimal(
            string: minorUnits,
            locale: Locale(identifier: "en_US_POSIX")
        ) else {
            return nil
        }

        return (value / 100)
            .formatted(.currency(code: currencyCode).locale(locale))
    }
}
