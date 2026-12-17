import SwiftUI
import UIKit

enum LenverVisualFoundation {
    enum Palette {
        static let action = Color("HF01BrandAction")
        static let actionLabel = Color("HF01BrandActionLabel")
        static let canvas = Color(uiColor: .systemGroupedBackground)
        static let groupedSurface = Color(uiColor: .secondarySystemGroupedBackground)
        static let primaryText = Color.primary
        static let secondaryText = Color.secondary
        static let separator = Color(uiColor: .separator)
        static let moneySurface = Color("HF01BrandPaper")
        static let moneyText = Color("HF01BrandInk")
        static let error = Color(uiColor: .systemRed)
        static let success = Color(uiColor: .systemGreen)
    }

    enum Typography {
        static let body = Font.body
        static let fieldLabel = Font.subheadline
        static let inlineMoney = Font.body.weight(.semibold)

        static var amountEntry: UIFont {
            UIFontMetrics(forTextStyle: .largeTitle).scaledFont(
                for: UIFont.systemFont(ofSize: 34, weight: .semibold)
            )
        }
    }

    enum Spacing {
        static let field: CGFloat = 8
        static let content: CGFloat = 16
        static let section: CGFloat = 20
    }

    enum Radius {
        static let field: CGFloat = 16
        static let group: CGFloat = 20
    }
}
