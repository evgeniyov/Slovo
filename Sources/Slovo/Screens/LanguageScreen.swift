import SlovoCore
import SwiftUI

/// Unified Language & Rules workspace combining Dictionary, Snippets, and Style.
struct LanguageScreen: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var loc: Localizer
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                PageHeader(loc.t("sidebar.language"), subtitle: loc.t("language.subtitle"))
                ChoiceChips(options: [
                    (LanguageTab.dictionary, loc.t("sidebar.dictionary")),
                    (LanguageTab.snippets, loc.t("sidebar.snippets")),
                    (LanguageTab.style, loc.t("sidebar.style"))
                ], selection: $model.languageTab, counts: [
                    .dictionary: model.dictionaryItems.count,
                    .snippets: model.snippetItems.count
                ])
            }
            .padding(.horizontal, 32)
            .padding(.top, 24)
            .padding(.bottom, 14)

            RowDivider()

            Group {
                switch model.languageTab {
                case .dictionary:
                    DictionaryScreen(embedded: true)
                case .snippets:
                    SnippetsScreen(embedded: true)
                case .style:
                    StyleScreen(embedded: true)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}
