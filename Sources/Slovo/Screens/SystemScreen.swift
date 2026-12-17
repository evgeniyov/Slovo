import SlovoCore
import SwiftUI

/// Inline Models & System workspace replacing the separate Settings modal.
struct SystemScreen: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var loc: Localizer
    @Environment(\.theme) private var theme
    @Environment(\.isSnapshot) private var isSnapshot

    /// Order puts Models & Recognition first so downloads and engine setup are immediately visible.
    private static let orderedSections: [SettingsSection] = [
        .recognition, .general, .system, .meetings, .integrations, .privacy, .about
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                PageHeader(loc.t("sidebar.system"), subtitle: loc.t("system.subtitle"))

                let chips = ChoiceChips(options: Self.orderedSections.map { ($0, loc.t($0.titleKey)) },
                                        selection: $model.settingsSection)
                if isSnapshot {
                    chips
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        chips
                    }
                }

                if let active = model.activeModelDownload {
                    ActiveDownloadBanner(download: active)
                }
            }
            .padding(.horizontal, 32)
            .padding(.top, 24)
            .padding(.bottom, 14)

            RowDivider()

            PanelScroll {
                SettingsSectionView(section: model.settingsSection)
                    .padding(.horizontal, 32)
                    .padding(.top, 18)
                    .padding(.bottom, 28)
            }
        }
    }
}

private struct ActiveDownloadBanner: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var loc: Localizer
    @Environment(\.theme) private var theme
    let download: ActiveModelDownload

    var body: some View {
        let percent = Int((download.progress * 100).rounded())
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(theme.accent)
                Text(loc.t("readiness.downloading", percent))
                    .font(theme.headlineFont)
                    .foregroundStyle(theme.textPrimary)
                Text("·")
                    .foregroundStyle(theme.textSecondary)
                Text(download.title)
                    .font(theme.bodyFont)
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Button(loc.t("common.cancel")) {
                    model.cancelActiveDownload(download)
                }
                .buttonStyle(SecondaryButtonStyle())
            }
            ThemedProgressBar(fraction: download.progress)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(theme.accentSoft, in: RoundedRectangle(cornerRadius: theme.cardCornerRadius))
        .overlay(RoundedRectangle(cornerRadius: theme.cardCornerRadius).strokeBorder(theme.panelBorder, lineWidth: 1))
    }
}
