import SlovoCore
import SwiftUI

struct HomeScreen: View {
    enum HistoryFilter: Hashable {
        case all
        case text
        case audio
    }

    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var loc: Localizer
    @Environment(\.theme) private var theme
    @AppStorage(SettingsKey.dictationKey) private var dictationKeyRaw = DictationKey.fn.rawValue
    @State private var query = ""
    @State private var filter: HistoryFilter = .all

    private var keySymbol: String {
        (DictationKey(rawValue: dictationKeyRaw) ?? .fn).symbol
    }

    var body: some View {
        let insights = model.insights
        let hasHistory = !model.historyEntries.isEmpty
        let groups = filteredGroups
        PanelScroll {
            HomeStack {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(loc.t("sidebar.home"))
                            .font(theme.pageTitleFont)
                            .foregroundStyle(theme.textPrimary)
                        HStack(spacing: 6) {
                            Text(loc.t("home.greeting", model.firstName))
                            KeycapBadge(symbol: keySymbol, size: 11)
                            Text(loc.t("home.greetingSuffix"))
                        }
                        .font(theme.captionFont)
                        .foregroundStyle(theme.textSecondary)
                        .lineLimit(1)
                    }

                    Spacer(minLength: 12)

                    ChoiceChips(options: [
                        (HomeTab.history, loc.t("home.history")),
                        (HomeTab.insights, loc.t("sidebar.insights"))
                    ], selection: $model.homeTab)
                }

                if model.homeTab == .insights {
                    InsightsScreen(embedded: true)
                } else {
                    if model.isBannerVisible(.home) {
                        BannerCard(headline: loc.t("home.banner.headline"), message: loc.t("home.banner.message"),
                                   buttonTitle: loc.t("home.banner.button"),
                                   action: { model.openLanguage(.dictionary) },
                                   onDismiss: { model.dismissBanner(.home) })
                    }

                    QuickTryCard(dictation: model.dictation, meetingRecorder: model.meetingRecorder, keySymbol: keySymbol)

                    CompactStatsStrip(insights: insights) {
                        model.homeTab = .insights
                    }

                    if hasHistory {
                        HStack(alignment: .center, spacing: 10) {
                            ChoiceChips(options: [
                                (HistoryFilter.all, loc.t("home.filter.all")),
                                (HistoryFilter.text, loc.t("outputMode.text")),
                                (HistoryFilter.audio, loc.t("outputMode.audioMessage"))
                            ], selection: $filter)
                            Spacer(minLength: 8)
                            SearchField(placeholder: loc.t("home.search"), text: $query)
                                .frame(width: 240)
                        }
                        if groups.isEmpty {
                            EmptyStateCard(symbol: "magnifyingglass", title: loc.t("home.search.empty.title"),
                                           message: loc.t("home.search.empty.message", query))
                        }
                        ForEach(groups, id: \.day) { group in
                            VStack(alignment: .leading, spacing: 8) {
                                SectionLabel(text: loc.dayTitle(group.day, now: model.now))
                                    .padding(.leading, 4)
                                VStack(spacing: 0) {
                                    ForEach(Array(group.entries.enumerated()), id: \.element.id) { index, entry in
                                        if index > 0 {
                                            RowDivider().padding(.horizontal, 16)
                                        }
                                        HistoryRow(entry: entry)
                                    }
                                }
                                .background(theme.panelBackground, in: RoundedRectangle(cornerRadius: theme.cardCornerRadius))
                                .clipShape(RoundedRectangle(cornerRadius: theme.cardCornerRadius))
                                .overlay(RoundedRectangle(cornerRadius: theme.cardCornerRadius)
                                    .strokeBorder(theme.panelBorder, lineWidth: 1))
                            }
                        }
                    } else {
                        EmptyStateCard(symbol: "waveform", title: loc.t("home.empty.title"),
                                       message: loc.t("home.empty.message", keySymbol))
                    }
                }
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 24)
        }
    }

    private var filteredGroups: [HistoryDayGroup] {
        let entries = model.historyEntries.filter { entry in
            switch filter {
            case .all:
                return true
            case .text:
                return entry.outputMode != .audioMessage || !entry.text.isEmpty
            case .audio:
                return entry.outputMode == .audioMessage
            }
        }
        return HistoryStore.groupedByDay(entries.filter { matchesSearch(query, $0.text, $0.appName ?? "") })
    }
}

/// Interactive quick-try strip so newly installed users immediately see how text dictation
/// and .m4a audio messages work and can test both in one click.
private struct QuickTryCard: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var loc: Localizer
    @Environment(\.theme) private var theme
    @ObservedObject var dictation: DictationController
    @ObservedObject var meetingRecorder: MeetingRecorder
    let keySymbol: String

    private var activeRecordingMode: DictationOutputMode? {
        if case let .recording(info) = dictation.state {
            return info.outputMode
        }
        return nil
    }

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(loc.t("home.try.title"))
                    .font(theme.headlineFont)
                    .foregroundStyle(theme.textPrimary)
                Text(loc.t("home.try.subtitle", keySymbol, model.settings.audioMessageShortcut.symbols))
                    .font(theme.captionFont)
                    .foregroundStyle(theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 10)
            HStack(spacing: 8) {
                Button {
                    if activeRecordingMode == .text {
                        dictation.finish()
                    } else {
                        dictation.startHandsFree(outputMode: .text)
                    }
                } label: {
                    Label(activeRecordingMode == .text ? loc.t("topbar.stop") : loc.t("home.try.text"),
                          systemImage: activeRecordingMode == .text ? "stop.fill" : "waveform")
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(meetingRecorder.isMeetingRecording || (activeRecordingMode != nil && activeRecordingMode != .text))

                Button {
                    dictation.toggleAudioMessage()
                } label: {
                    Label(activeRecordingMode == .audioMessage ? loc.t("topbar.stop") : loc.t("home.try.audio"),
                          systemImage: activeRecordingMode == .audioMessage ? "stop.fill" : "mic.fill")
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(meetingRecorder.isMeetingRecording || (activeRecordingMode != nil && activeRecordingMode != .audioMessage))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .background(theme.insetBackground, in: RoundedRectangle(cornerRadius: theme.cardCornerRadius))
        .overlay(RoundedRectangle(cornerRadius: theme.cardCornerRadius).strokeBorder(theme.panelBorder, lineWidth: 1))
    }
}

private struct HomeStack<Content: View>: View {
    @Environment(\.isSnapshot) private var isSnapshot
    @ViewBuilder let content: () -> Content

    var body: some View {
        if isSnapshot {
            VStack(alignment: .leading, spacing: 18, content: content)
        } else {
            // Build the day groups as they approach the scroll viewport.
            LazyVStack(alignment: .leading, spacing: 18, content: content)
        }
    }
}

/// Single-line clickable summary bar that replaces the oversized 3-column hero stats card;
/// clicking jumps straight to the Insights tab.
private struct CompactStatsStrip: View {
    @EnvironmentObject private var loc: Localizer
    @Environment(\.theme) private var theme
    let insights: Insights
    let onOpenInsights: () -> Void

    var body: some View {
        Button(action: onOpenInsights) {
            HStack(spacing: 16) {
                metric(label: loc.t("home.stats.totalWords"),
                       value: loc.number(insights.totalWords),
                       detail: loc.plural("plural.dictations", insights.dictationCount))
                dot
                metric(label: loc.t("home.stats.wpm"),
                       value: loc.number(Int(insights.wordsPerMinute.rounded())),
                       detail: loc.t("home.stats.wpm.caption"))
                dot
                metric(label: loc.t("home.stats.streak"),
                       value: loc.number(insights.currentStreak),
                       detail: loc.t("home.stats.longest", loc.plural("plural.days", insights.longestStreak)))
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(theme.textSecondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(theme.insetBackground, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(theme.panelBorder, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var dot: some View {
        Rectangle().fill(theme.divider).frame(width: 1, height: 14)
    }

    private func metric(label: String, value: String, detail: String) -> some View {
        HStack(spacing: 6) {
            Text(value)
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .foregroundStyle(theme.textPrimary)
            Text(label)
                .font(theme.captionFont)
                .foregroundStyle(theme.textSecondary)
                .lineLimit(1)
        }
        .help(detail)
    }
}

private struct HistoryRow: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var loc: Localizer
    @Environment(\.theme) private var theme
    @State private var isHovering = false
    @State private var justCopied = false
    @State private var isConfirmingDelete = false
    let entry: HistoryEntry

    private var showsActions: Bool {
        isHovering || model.snapshot?.hoveredRowID == entry.id
    }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Text(loc.timeText(entry.date))
                .font(theme.monoCaptionFont)
                .foregroundStyle(theme.textSecondary)
                .frame(width: 58, alignment: .leading)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 6) {
                if isAudioMessage {
                    audioMessagePill
                } else if entry.isUnrecognized {
                    unrecognizedLine
                } else {
                    Text(entry.text)
                        .font(.system(size: 13.5))
                        .foregroundStyle(theme.textPrimary)
                        .lineSpacing(2.5)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                metaLine
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            actions
                .frame(width: 118, alignment: .topTrailing)
                .opacity(showsActions ? 1 : 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(showsActions ? theme.rowHover : Color.clear)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .confirmationDialog(loc.t("home.delete.title"), isPresented: $isConfirmingDelete) {
            Button(loc.t("common.delete"), role: .destructive) {
                model.deleteHistoryEntry(entry.id)
            }
            Button(loc.t("common.cancel"), role: .cancel) {}
        } message: {
            Text(loc.t("home.delete.message"))
        }
        // The action bar appears only under the pointer; VoiceOver and keyboard users get
        // the same actions on the row itself.
        .accessibilityElement(children: .combine)
        .accessibilityActions {
            if entry.audioFileName != nil {
                Button(model.playingEntryID == entry.id ? loc.t("home.action.stop") : loc.t("home.action.play")) {
                    model.togglePlayback(entry)
                }
            }
            Button(loc.t("home.action.copy")) {
                copyEntry()
            }
            if entry.audioFileName != nil, !model.rerunningEntryIDs.contains(entry.id) {
                ForEach(model.readyEngines(excluding: entry.text.isEmpty ? nil : entry.engineID), id: \.self) { engine in
                    Button(loc.t("home.action.rerunWith", engine.displayName)) {
                        model.rerun(entry, with: engine)
                    }
                }
            }
            Button(loc.t("home.action.delete")) {
                isConfirmingDelete = true
            }
        }
    }

    private var audioMessagePill: some View {
        let isPlaying = model.playingEntryID == entry.id
        return HStack(spacing: 10) {
            if entry.audioFileName != nil {
                Button {
                    model.togglePlayback(entry)
                } label: {
                    Image(systemName: isPlaying ? "stop.fill" : "play.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(theme.primaryButtonText)
                        .frame(width: 24, height: 24)
                        .background(theme.accent, in: Circle())
                }
                .buttonStyle(.plain)
            }
            Image(systemName: "waveform")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(theme.accentText)
            Text(loc.t("outputMode.audioMessage"))
                .font(theme.bodyMediumFont)
                .foregroundStyle(theme.textPrimary)
            Text("·")
                .foregroundStyle(theme.textSecondary)
            Text(clockText(entry.duration))
                .font(theme.monoCaptionFont)
                .foregroundStyle(theme.textSecondary)
            Text(".m4a")
                .font(theme.monoCaptionFont)
                .foregroundStyle(theme.accentText)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(theme.accentSoft, in: Capsule())
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(theme.insetBackground, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(theme.panelBorder, lineWidth: 1))
    }

    /// A recording kept after a failed or cancelled dictation, with the way to get its text.
    private var unrecognizedLine: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(theme.warning)
            Text(loc.t("home.unrecognized"))
                .font(theme.bodyMediumFont)
                .foregroundStyle(theme.textPrimary)
            if entry.audioFileName != nil {
                Button(loc.t("home.action.recognize")) {
                    if let engine = model.recognitionEngine(for: entry) {
                        model.rerun(entry, with: engine)
                    } else {
                        model.openSettings(.recognition)
                    }
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(model.rerunningEntryIDs.contains(entry.id))
            }
        }
    }

    private var isAudioMessage: Bool {
        entry.outputMode == .audioMessage && entry.text.isEmpty
    }

    private func copyEntry() {
        if entry.text.isEmpty {
            guard model.copyAudioToPasteboard(entry) else { return }
        } else {
            model.copyToPasteboard(entry.text)
        }
        justCopied = true
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            justCopied = false
        }
    }

    private var metaLine: some View {
        HStack(spacing: 6) {
            if let appName = entry.appName {
                AppIconView(bundleID: entry.appBundleID, name: appName, size: 14)
                Text(appName)
                separator
            }
            if !entry.isUnrecognized {
                Text(isAudioMessage ? loc.t("outputMode.audioMessage") : entry.engineID.displayName)
                separator
            }
            Text(clockText(entry.duration))
            if entry.fixesCount > 0 {
                separator
                Text(loc.plural("plural.fixes", entry.fixesCount))
                    .foregroundStyle(theme.accentText)
            }
            if model.rerunningEntryIDs.contains(entry.id) {
                separator
                Text(loc.t("home.rerun.running"))
                    .foregroundStyle(theme.accentText)
            }
        }
        .font(theme.captionFont)
        .foregroundStyle(theme.textSecondary)
        .lineLimit(1)
    }

    private var separator: some View {
        Text("·")
    }

    private var actions: some View {
        HoverActionBar {
            if entry.audioFileName != nil {
                let isPlaying = model.playingEntryID == entry.id
                IconButton(symbol: isPlaying ? "stop.fill" : "play.fill",
                           help: isPlaying ? loc.t("home.action.stop") : loc.t("home.action.play")) {
                    model.togglePlayback(entry)
                }
            }
            IconButton(symbol: justCopied ? "checkmark" : "doc.on.doc",
                       help: loc.t("home.action.copy"), tint: justCopied ? theme.success : nil) {
                copyEntry()
            }
            .disabled(entry.text.isEmpty && entry.audioFileName == nil)
            MenuButton(entries: rerunEntries) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(theme.textSecondary)
                    .frame(width: 26, height: 26)
            }
            .help(loc.t("home.action.rerun"))
            .accessibilityLabel(loc.t("home.action.rerun"))
            .disabled(model.rerunningEntryIDs.contains(entry.id))
            IconButton(symbol: "trash", help: loc.t("home.action.delete")) {
                isConfirmingDelete = true
            }
        }
    }

    private func rerunEntries() -> [MenuEntry] {
        var entries: [MenuEntry] = [.header(loc.t("home.rerun.header"))]
        for engine in EngineID.transcriptionEngines {
            if !entry.text.isEmpty && engine == entry.engineID {
                entries.append(.action(engine.displayName, isChecked: true, isEnabled: false) {})
            } else if model.modelStatus(engine).isUsable {
                entries.append(.action(engine.displayName) { model.rerun(entry, with: engine) })
            } else {
                entries.append(.action(loc.t("home.rerun.unavailable", engine.displayName), isEnabled: false) {})
            }
        }
        if entry.audioFileName == nil {
            // Without the recording there is nothing to transcribe again.
            return [.header(loc.t("home.rerun.noAudio"))]
        }
        return entries
    }
}
