import AppKit
import SlovoCore
import SwiftUI

/// The main window: Variant A ("Warm Studio") layout with 5 sidebar sections,
/// live model download card, and a persistent top control bar.
struct MainWindowView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var loc: Localizer
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 0) {
            Sidebar()
                .frame(width: 242)
            VStack(spacing: 0) {
                StudioTopBar(dictation: model.dictation, meetingRecorder: model.meetingRecorder)
                RowDivider()
                ScreenContent(screen: model.selectedScreen)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(theme.panelBackground)
            .clipShape(RoundedRectangle(cornerRadius: theme.panelCornerRadius))
            .overlay(RoundedRectangle(cornerRadius: theme.panelCornerRadius).strokeBorder(theme.panelBorder, lineWidth: 1))
            .padding(.vertical, 10)
            .padding(.trailing, 10)
        }
        .frame(minWidth: 920, minHeight: 620)
        .background(theme.windowBackground)
        .sheet(isPresented: $model.isSettingsPresented) {
            AppRoot(model: model) {
                SettingsSheet()
            }
        }
        .sheet(isPresented: $model.isShortcutsPresented) {
            AppRoot(model: model) {
                ShortcutsSheet()
            }
        }
        .alert(model.alert?.title ?? "",
               isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } }),
               presenting: model.alert) { _ in
            Button(loc.t("common.ok")) {}
        } message: { alert in
            Text(alert.message)
        }
    }
}

/// Persistent control bar across the top of the workspace: microphone, output mode,
/// active download badge, shortcut hints, and one-click record button.
private struct StudioTopBar: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var loc: Localizer
    @Environment(\.theme) private var theme
    @ObservedObject var dictation: DictationController
    @ObservedObject var meetingRecorder: MeetingRecorder
    @AppStorage(SettingsKey.microphoneUID) private var microphoneUID = ""
    @AppStorage(SettingsKey.dictationOutputMode) private var outputModeRaw = DictationOutputMode.text.rawValue
    @AppStorage(SettingsKey.dictationKey) private var dictationKeyRaw = DictationKey.fn.rawValue

    private var outputMode: DictationOutputMode {
        DictationOutputMode(rawValue: outputModeRaw) ?? .text
    }

    private var keySymbol: String {
        (DictationKey(rawValue: dictationKeyRaw) ?? .fn).symbol
    }

    private var activeMicrophoneName: String {
        if microphoneUID.isEmpty {
            return model.microphones.first?.name ?? loc.t("settings.general.microphone.default")
        }
        return model.microphones.first(where: { $0.uid == microphoneUID })?.name
            ?? loc.t("settings.general.microphone.default")
    }

    private var isRecording: Bool {
        dictation.state.isRecording
    }

    var body: some View {
        HStack(spacing: 10) {
            MenuButton(entries: microphoneEntries) {
                HStack(spacing: 6) {
                    Image(systemName: "mic.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.accentText)
                    Text(activeMicrophoneName)
                        .font(theme.captionMediumFont)
                        .foregroundStyle(theme.textPrimary)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(theme.textSecondary)
                }
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(theme.insetBackground, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(theme.panelBorder, lineWidth: 1))
            }
            .help(loc.t("settings.general.microphone"))

            outputModePicker

            Spacer(minLength: 8)

            if let download = model.activeModelDownload {
                Button {
                    model.openSettings(download.isSpeakerModel ? .meetings : .recognition)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 11))
                        Text("\(Int((download.progress * 100).rounded()))%")
                            .font(theme.monoCaptionFont)
                            .fontWeight(.semibold)
                    }
                    .foregroundStyle(theme.accentText)
                    .padding(.horizontal, 9)
                    .frame(height: 26)
                    .background(theme.accentSoft, in: Capsule())
                }
                .buttonStyle(.plain)
                .help(download.title)
            } else {
                HStack(spacing: 6) {
                    Text(loc.t("topbar.textKey"))
                        .font(theme.captionFont)
                        .foregroundStyle(theme.textSecondary)
                    KeycapBadge(symbol: keySymbol, size: 11)
                    Text(loc.t("topbar.audioKey"))
                        .font(theme.captionFont)
                        .foregroundStyle(theme.textSecondary)
                        .padding(.leading, 4)
                    Text(model.settings.audioMessageShortcut.symbols)
                        .font(theme.monoCaptionFont)
                        .foregroundStyle(theme.textPrimary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(theme.insetBackground, in: RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(theme.panelBorder, lineWidth: 1))
                }
            }

            Button {
                if isRecording {
                    dictation.finish()
                } else if outputMode == .audioMessage {
                    dictation.toggleAudioMessage()
                } else {
                    dictation.startHandsFree()
                }
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(isRecording ? Color.white : theme.primaryButtonText)
                        .frame(width: 6, height: 6)
                    Text(isRecording ? loc.t("topbar.stop") : loc.t("topbar.record"))
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(isRecording ? Color.white : theme.primaryButtonText)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(isRecording ? theme.destructive : theme.primaryButtonBackground,
                            in: RoundedRectangle(cornerRadius: 7))
            }
            .buttonStyle(.plain)
            .disabled(meetingRecorder.isMeetingRecording)
        }
        .padding(.horizontal, 18)
        .frame(height: 46)
        .background(theme.panelBackground)
    }

    private var outputModePicker: some View {
        HStack(spacing: 2) {
            modePill(.text, title: loc.t("outputMode.text"))
            modePill(.audioMessage, title: loc.t("outputMode.audioMessage"))
        }
        .padding(2)
        .background(theme.insetBackground, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.panelBorder, lineWidth: 1))
    }

    private func modePill(_ mode: DictationOutputMode, title: String) -> some View {
        let selected = outputMode == mode
        return Button {
            outputModeRaw = mode.rawValue
        } label: {
            Text(title)
                .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? theme.textPrimary : theme.textSecondary)
                .padding(.horizontal, 9)
                .frame(height: 22)
                .background(selected ? theme.panelBackground : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                .shadow(color: selected ? theme.shadow.opacity(0.6) : .clear, radius: 1, y: 1)
        }
        .buttonStyle(.plain)
    }

    private func microphoneEntries() -> [MenuEntry] {
        var entries: [MenuEntry] = [
            .action(loc.t("settings.general.microphone.default"), isChecked: microphoneUID.isEmpty) {
                microphoneUID = ""
            }
        ]
        if !model.microphones.isEmpty {
            entries.append(.separator)
            for device in model.microphones {
                entries.append(.action(device.name, isChecked: microphoneUID == device.uid) {
                    microphoneUID = device.uid
                })
            }
        }
        return entries
    }
}

private struct Sidebar: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var loc: Localizer
    @Environment(\.theme) private var theme
    @AppStorage(SettingsKey.appearance) private var appearanceRaw = AppAppearance.system.rawValue

    private var appearance: AppAppearance {
        AppAppearance(rawValue: appearanceRaw) ?? .system
    }

    private var appearanceSymbol: String {
        switch appearance {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon"
        }
    }

    private func cycleAppearance() {
        switch appearance {
        case .system: appearanceRaw = AppAppearance.light.rawValue
        case .light: appearanceRaw = AppAppearance.dark.rawValue
        case .dark: appearanceRaw = AppAppearance.system.rawValue
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                AppLogo(size: 22)
                Text("Slovo")
                    .font(theme.logoFont)
                    .foregroundStyle(theme.textPrimary)
            }
            .padding(.horizontal, 10)
            .padding(.top, 38)
            .padding(.bottom, 14)

            ForEach(Screen.allCases) { screen in
                SidebarRow(title: loc.t(screen.titleKey), symbol: screen.symbol,
                           badge: badge(for: screen), isSelected: model.selectedScreen == screen) {
                    model.selectedScreen = screen
                }
            }
            Spacer(minLength: 12)
            ReadinessCard()
                .padding(.bottom, 8)
            HStack(spacing: 4) {
                MenuButton(entries: {
                    [
                        .action(loc.t("help.shortcuts")) { model.showShortcuts() },
                        .action(loc.t("help.troubleshooting")) { model.showTroubleshooting() },
                        .separator,
                        .action(loc.t("help.openModels")) { model.openModelsFolder() },
                        .action(loc.t("help.openLogs")) { model.openLogs() },
                        .separator,
                        .action(loc.t("help.showOnboarding")) { model.showOnboarding() }
                    ]
                }) {
                    SidebarRowLabel(title: loc.t("sidebar.help"), symbol: "questionmark.circle", badge: nil, isSelected: false)
                }
                IconButton(symbol: appearanceSymbol, help: loc.t("settings.system.theme")) {
                    cycleAppearance()
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 14)
        .sheet(isPresented: $model.isTroubleshootingPresented) {
            AppRoot(model: model) {
                TroubleshootingSheet()
            }
        }
    }

    private func badge(for screen: Screen) -> String? {
        switch screen {
        case .home:
            let count = model.historyEntries.count
            return count > 0 ? "\(count)" : nil
        case .meetings:
            let count = model.meetingItems.count
            return count > 0 ? "\(count)" : nil
        case .scratchpad:
            let count = model.noteItems.count
            return count > 0 ? "\(count)" : nil
        case .language:
            let count = model.dictionaryItems.count + model.snippetItems.count
            return count > 0 ? "\(count)" : nil
        case .system:
            if let download = model.activeModelDownload {
                return "\(Int((download.progress * 100).rounded()))%"
            }
            return nil
        }
    }
}

private struct SidebarRow: View {
    let title: String
    let symbol: String
    let badge: String?
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            SidebarRowLabel(title: title, symbol: symbol, badge: badge, isSelected: isSelected)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct SidebarRowLabel: View {
    @Environment(\.theme) private var theme
    @State private var isHovering = false
    let title: String
    let symbol: String
    let badge: String?
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 13))
                .foregroundStyle(isSelected ? theme.accentText : theme.textSecondary)
                .frame(width: 18)
            Text(title)
                .lineLimit(1)
            Spacer(minLength: 4)
            if let badge {
                Text(badge)
                    .font(theme.monoCaptionFont)
                    .foregroundStyle(isSelected ? theme.accentText : theme.textSecondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(isSelected ? theme.panelBackground.opacity(0.8) : theme.divider, in: Capsule())
            }
        }
        .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
        .foregroundStyle(isSelected ? theme.accentText : theme.textPrimary)
        .padding(.horizontal, 9)
        .frame(height: 33)
        .background(isSelected ? theme.sidebarSelection : (isHovering ? theme.rowHover : Color.clear),
                    in: RoundedRectangle(cornerRadius: theme.rowCornerRadius))
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
    }
}

/// Live status & model download progress card pinned at the bottom of the sidebar.
private struct ReadinessCard: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var loc: Localizer
    @Environment(\.theme) private var theme
    @AppStorage(SettingsKey.dictationKey) private var dictationKeyRaw = DictationKey.fn.rawValue

    private var keySymbol: String {
        (DictationKey(rawValue: dictationKeyRaw) ?? .fn).symbol
    }

    var body: some View {
        if let active = model.activeModelDownload {
            downloadCard(active)
        } else {
            switch model.readiness {
            case .checking:
                EmptyView()
            case let .ready(engine):
                statusCard(color: theme.success, title: loc.t("readiness.ready"), detail: engine.displayName,
                           keycap: keySymbol, cta: nil, action: nil)
            case .readyAudioOnly:
                statusCard(color: theme.success, title: loc.t("readiness.ready"), detail: loc.t("outputMode.audioMessage"),
                           keycap: keySymbol, cta: nil, action: nil)
            case .permissionsNeeded:
                statusCard(color: theme.warning, title: loc.t("readiness.permissions"), detail: loc.t("readiness.permissions.detail"),
                           keycap: nil, cta: nil, action: { model.showOnboarding(.permissions) })
            case let .modelMissing(engine):
                statusCard(color: theme.warning, title: loc.t("readiness.modelMissing"), detail: engine.displayName,
                           keycap: nil, cta: loc.t("readiness.download"), action: {
                               model.openSettings(.recognition)
                               model.models.startDownload(engine)
                           })
            case let .downloading(engine, progress):
                downloadCard(ActiveModelDownload(title: engine.displayName, progress: progress,
                                                 engineID: engine, isSpeakerModel: false))
            }
        }
    }

    private func downloadCard(_ download: ActiveModelDownload) -> some View {
        let percent = Int((download.progress * 100).rounded())
        return VStack(alignment: .leading, spacing: 7) {
            Button {
                model.openSettings(download.isSpeakerModel ? .meetings : .recognition)
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Circle().fill(theme.accent).frame(width: 7, height: 7)
                        Text(loc.t("readiness.downloading", percent))
                            .font(theme.captionMediumFont)
                            .foregroundStyle(theme.textPrimary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    Text(download.title)
                        .font(theme.captionFont)
                        .foregroundStyle(theme.textSecondary)
                        .lineLimit(1)
                    ThemedProgressBar(fraction: download.progress)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            HStack {
                Spacer()
                Button(loc.t("common.cancel")) {
                    model.cancelActiveDownload(download)
                }
                .buttonStyle(.plain)
                .font(theme.captionMediumFont)
                .foregroundStyle(theme.textSecondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(theme.panelBackground, in: RoundedRectangle(cornerRadius: theme.rowCornerRadius))
        .overlay(RoundedRectangle(cornerRadius: theme.rowCornerRadius).strokeBorder(theme.accent.opacity(0.4), lineWidth: 1))
    }

    private func statusCard(color: Color, title: String, detail: String, keycap: String?,
                            cta: String?, action: (() -> Void)?) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Button {
                action?()
            } label: {
                HStack(alignment: .top, spacing: 8) {
                    Circle()
                        .fill(color)
                        .frame(width: 7, height: 7)
                        .padding(.top, 4)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title)
                            .font(theme.captionMediumFont)
                            .foregroundStyle(theme.textPrimary)
                        Text(detail)
                            .font(theme.captionFont)
                            .foregroundStyle(theme.textSecondary)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 4)
                    if let keycap {
                        KeycapBadge(symbol: keycap, size: 11)
                    } else if action != nil && cta == nil {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(theme.textSecondary)
                            .padding(.top, 3)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(action == nil)

            if let cta, let action {
                Button(action: action) {
                    Text(cta)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(theme.primaryButtonText)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(theme.primaryButtonBackground, in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(theme.panelBackground, in: RoundedRectangle(cornerRadius: theme.rowCornerRadius))
        .overlay(RoundedRectangle(cornerRadius: theme.rowCornerRadius).strokeBorder(theme.panelBorder, lineWidth: 1))
    }
}

private struct ScreenContent: View {
    let screen: Screen

    var body: some View {
        switch screen {
        case .home: HomeScreen()
        case .meetings: MeetingsScreen()
        case .scratchpad: ScratchpadScreen()
        case .language: LanguageScreen()
        case .system: SystemScreen()
        }
    }
}

/// Owns the main window and reports when it opens or closes, so the Dock icon follows.
@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let model: AppModel
    private let onOpenChange: () -> Void

    /// True from `show()` until the window closes; a minimized window is still open.
    private(set) var isOpen = false

    init(model: AppModel, onOpenChange: @escaping () -> Void = {}) {
        self.model = model
        self.onOpenChange = onOpenChange
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 730),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: true)
        super.init()
        window.title = "Slovo"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.minSize = NSSize(width: 920, height: 620)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: AppRoot(model: model) { MainWindowView() })
        window.center()
        window.setFrameAutosaveName("SlovoMainWindow")
        window.delegate = self
    }

    var isVisible: Bool {
        window.isVisible
    }

    func show() {
        isOpen = true
        onOpenChange()
        // The policy change settles before activation; activating in the same turn can
        // leave the previous app's menu bar in place.
        DispatchQueue.main.async { [window] in
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
        }
    }

    func windowWillClose(_ notification: Notification) {
        model.playback.stop()
        model.meetingPlayback.stop()
        isOpen = false
        onOpenChange()
    }
}
