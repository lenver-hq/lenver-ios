import Foundation
import Testing
@testable import Lenver

struct LenverLocaleTests {
    @Test
    func languageSelectsFormattingLocaleWithoutUsingDeviceRegion() {
        #expect(LenverLocale.forLanguage("pt-BR") == Locale(identifier: "pt_BR"))
        #expect(LenverLocale.forLanguage("en") == Locale(identifier: "en_US"))
        #expect(LenverLocale.forLanguage("en-GB") == Locale(identifier: "en_US"))
    }

    @MainActor
    @Test
    func currencyKeepsBRLAndUsesSelectedLanguageSeparators() {
        let brazilian = MvpAccountViewModel.money("123450", locale: LenverLocale.forLanguage("pt-BR"))
        let english = MvpAccountViewModel.money("123450", locale: LenverLocale.forLanguage("en"))
        #expect(brazilian == "R$\u{00A0}1.234,50")
        #expect(english == "R$1,234.50")
    }

    @Test
    func transactionEntryKeepsBRLAndUsesSelectedLanguageSeparators() {
        let brazilian = CreateTransactionInputNormalizer.formattedSignedBRLAmount(
            from: "123450", transactionType: .expense,
            locale: LenverLocale.forLanguage("pt-BR")
        )
        let english = CreateTransactionInputNormalizer.formattedSignedBRLAmount(
            from: "123450", transactionType: .expense,
            locale: LenverLocale.forLanguage("en")
        )

        #expect(brazilian == "-R$ 1.234,50")
        #expect(english == "-R$1,234.50")
    }

    @Test
    func auditTermsResolveInBothSupportedLanguages() {
        let brazilian = localizedBundle("pt-BR")
        let english = localizedBundle("en")

        #expect(brazilian?.localizedString(forKey: "Invalidar lançamento", value: nil, table: nil) == "Invalidar lançamento")
        #expect(english?.localizedString(forKey: "Invalidar lançamento", value: nil, table: nil) == "Invalidate transaction")
        #expect(english?.localizedString(forKey: "Divergência em aberto", value: nil, table: nil) == "Open discrepancy")
        #expect(brazilian?.localizedString(forKey: "Amount", value: nil, table: nil) == "Valor")
        #expect(english?.localizedString(forKey: "Amount", value: nil, table: nil) == "Amount")
        #expect(brazilian?.localizedString(forKey: "Saldo atual", value: nil, table: nil) == "Saldo atual")
        #expect(english?.localizedString(forKey: "Saldo atual", value: nil, table: nil) == "Current balance")
        #expect(brazilian?.localizedString(forKey: "Import statement", value: nil, table: nil) == "Importar extrato")
        #expect(english?.localizedString(forKey: "Import statement", value: nil, table: nil) == "Import statement")
        #expect(brazilian?.localizedString(forKey: "Choose an OFX file", value: nil, table: nil) == "Escolher arquivo OFX")
        #expect(english?.localizedString(forKey: "Choose an OFX file", value: nil, table: nil) == "Choose an OFX file")
    }

    @Test
    func ofxActionsResolveInBothSupportedLanguages() {
        let brazilian = localizedBundle("pt-BR")
        let english = localizedBundle("en")
        let actions = [
            ("Review import", "Revisar importação"),
            ("Reserve import", "Reservar importação"),
            ("Confirm import", "Confirmar importação"),
            ("Check again", "Verificar novamente"),
            ("Finish", "Concluir"),
            ("Change decision", "Alterar decisão"),
            ("Review possible duplicate", "Revisar possível duplicidade"),
            ("Close original reservation", "Encerrar a reserva original")
        ]
        for (key, translation) in actions {
            #expect(brazilian?.localizedString(forKey: key, value: nil, table: nil) == translation)
            #expect(english?.localizedString(forKey: key, value: nil, table: nil) == key)
        }
    }

    private func localizedBundle(_ language: String) -> Bundle? {
        guard let path = Bundle.main.path(forResource: language, ofType: "lproj") else { return nil }
        return Bundle(path: path)
    }

    @Test
    func apiErrorsDoNotExposeRawServerMessages() {
        let serverMessage = "Internal Server Error"
        let serverError = APIError.server(statusCode: 500, message: serverMessage)
        let rejectedError = APIError.badRequest(messages: [serverMessage])

        #expect(serverError.localizedDescription == String(localized: "The server could not complete the request."))
        #expect(rejectedError.localizedDescription == String(localized: "The request was rejected."))
        #expect(serverError.localizedDescription != serverMessage)
    }

    @Test
    func civilDayLabelsUseLanguageAndAccountTimeZone() {
        let zone = TimeZone(identifier: "America/Sao_Paulo")!
        let brazilian = MvpRecoveryTime.occurrenceDayLabel(
            "2026-12-09", in: zone, locale: LenverLocale.forLanguage("pt-BR")
        )
        let english = MvpRecoveryTime.occurrenceDayLabel(
            "2026-12-09", in: zone, locale: LenverLocale.forLanguage("en")
        )

        #expect(brazilian == "9 de dez. de 2026")
        #expect(english == "Dec 9, 2026")
        #expect(MvpRecoveryTime.occurrenceDayLabel("2026-02-30", in: zone) == "2026-02-30")
    }

    @Test
    func retryDurationUsesLocalizedSingularAndPlural() {
        let brazilian = LenverLocale.forLanguage("pt-BR")
        let english = LenverLocale.forLanguage("en")
        func format(_ seconds: Int, locale: Locale) -> String {
            Duration.seconds(seconds).formatted(
                .units(allowed: [.seconds], width: .wide).locale(locale)
            )
        }

        #expect(format(1, locale: english) == "1 second")
        #expect(format(2, locale: english) == "2 seconds")
        #expect(format(1, locale: brazilian) == "1 segundo")
        #expect(format(2, locale: brazilian) == "2 segundos")
    }
}
