import SlovoCore
import SwiftUI

struct MeetingTrimSheet: View {
    private enum Preview: Equatable {
        case selection(end: TimeInterval)
        case result
    }

    private enum Operation {
        case preparingPreview
        case saving
    }

    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var loc: Localizer
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @StateObject private var playback = MeetingPlayback()
    @State private var startText = "00:00"
    @State private var endText: String
    @State private var cuts: [Range<TimeInterval>]
    @State private var preview: Preview?
    @State private var previewFolder: URL?
    @State private var operation: Operation?
    @State private var failure: String?
    let meeting: MeetingRecord

    init(meeting: MeetingRecord, initialCuts: [Range<TimeInterval>] = []) {
        self.meeting = meeting
        _endText = State(initialValue: Self.timeText(meeting.duration))
        _cuts = State(initialValue: initialCuts)
    }

    private var selection: Range<TimeInterval>? {
        let endTime = endText == Self.timeText(meeting.duration) ? meeting.duration : time(endText)
        guard let start = time(startText), let end = endTime,
              start >= 0, start < end, end <= meeting.duration else { return nil }
        return start..<end
    }

    private var plan: MeetingEditPlan? { edit(removing: cuts) }

    private var cutSelection: MeetingEditPlan? {
        selection.flatMap { edit(removing: cuts + [$0]) }
    }

    private var keepSelection: MeetingEditPlan? {
        guard let selection else { return nil }
        let outside = [0..<selection.lowerBound, selection.upperBound..<meeting.duration].filter { !$0.isEmpty }
        return edit(removing: cuts + outside)
    }

    var body: some View {
        SheetContainer(title: loc.t("meetings.trim.action"), width: 600) {
            VStack(alignment: .leading, spacing: 14) {
                Text(loc.t("meetings.trim.detail"))
                    .font(theme.bodyFont)
                    .foregroundStyle(theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                timeline
                selectionControls
                if !cuts.isEmpty {
                    cutList
                }
                HStack(spacing: 10) {
                    if meeting.hasAudio {
                        Button(action: playResult) {
                            let isPlaying = preview == .result
                            Label(loc.t(isPlaying ? "meetings.trim.stopPreview" : "meetings.trim.previewResult"),
                                  systemImage: isPlaying ? "stop.fill" : "play.fill")
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        .disabled(cuts.isEmpty || plan == nil)
                    }
                    Spacer()
                    if let plan {
                        Text(loc.t("meetings.trim.length", Self.timeText(plan.duration)))
                            .font(theme.captionFont.monospacedDigit())
                            .foregroundStyle(theme.textSecondary)
                    }
                }
                .disabled(operation != nil)
                if let failure {
                    InlineNotice(symbol: "exclamationmark.triangle", text: failure, tone: .destructive)
                }
            }
        } footer: {
            if operation != nil {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel(loc.t(operation == .saving ? "meetings.trim.saving" : "meetings.trim.preparingPreview"))
            }
            Spacer()
            Button(loc.t("common.cancel")) { dismiss() }
                .buttonStyle(SecondaryButtonStyle())
                .keyboardShortcut(.cancelAction)
                .disabled(operation != nil)
            Button(loc.t("meetings.trim.save"), action: save)
                .buttonStyle(PrimaryButtonStyle())
                .disabled(operation != nil || cuts.isEmpty || plan == nil)
        }
        .interactiveDismissDisabled(operation != nil)
        .onAppear { model.meetingPlayback.pause() }
        .onDisappear { stopPreview() }
        .onChange(of: startText) { _, _ in stopSelectionPreview() }
        .onChange(of: endText) { _, _ in stopSelectionPreview() }
        .task(id: preview) {
            guard let preview else { return }
            while !Task.isCancelled {
                if !playback.isPlaying {
                    stopPreview()
                    return
                }
                if case let .selection(end) = preview, playback.currentTime() >= end {
                    stopPreview()
                    return
                }
                try? await Task.sleep(for: .milliseconds(30))
            }
        }
    }

    private var timeline: some View {
        VStack(spacing: 5) {
            TimelineView(.animation(minimumInterval: 0.05, paused: preview == nil)) { _ in
                MeetingEditTimeline(duration: meeting.duration, cuts: cuts, selection: selection,
                                    playhead: currentSourcePosition, select: select)
            }
            HStack {
                Text("00:00")
                Spacer()
                Text(Self.timeText(meeting.duration))
            }
            .font(theme.monoCaptionFont)
            .foregroundStyle(theme.textSecondary)
        }
        .disabled(operation != nil)
    }

    private var currentSourcePosition: TimeInterval? {
        switch preview {
        case .none: return nil
        case .selection: return playback.currentTime()
        case .result: return plan?.sourceTime(forOutputTime: playback.currentTime())
        }
    }

    private var selectionControls: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 12) {
                timeField("meetings.trim.start", text: $startText)
                timeField("meetings.trim.end", text: $endText)
                if meeting.hasAudio {
                    Spacer()
                    Button(action: playSelection) {
                        let active = isPlayingSelection
                        Label(loc.t(active ? "meetings.trim.stopPreview" : "meetings.trim.preview"),
                              systemImage: active ? "stop.fill" : "play.fill")
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(selection == nil)
                }
            }
            HStack(spacing: 8) {
                Button {
                    if let cutSelection { apply(cutSelection.removed) }
                } label: {
                    Label(loc.t("meetings.trim.cutSelection"), systemImage: "scissors")
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(cutSelection == nil || cutSelection?.removed == cuts)
                Button(loc.t("meetings.trim.keepSelection")) {
                    if let keepSelection { apply(keepSelection.removed) }
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(keepSelection == nil || keepSelection?.removed == cuts)
            }
        }
        .disabled(operation != nil)
    }

    private var cutList: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(loc.t("meetings.trim.cuts"))
                    .font(theme.bodyMediumFont)
                Spacer()
                Button(loc.t("meetings.trim.reset")) { apply([]) }
                    .buttonStyle(SecondaryButtonStyle())
            }
            PanelScroll {
                VStack(spacing: 4) {
                    ForEach(cuts, id: \.self) { cut in
                        HStack {
                            let times = loc.t("meetings.trim.interval", Self.timeText(cut.lowerBound), Self.timeText(cut.upperBound))
                            Text(times)
                                .font(theme.monoCaptionFont)
                            Spacer()
                            Button(loc.t("meetings.trim.restore")) {
                                apply(cuts.filter { $0 != cut })
                            }
                            .buttonStyle(SecondaryButtonStyle())
                            .accessibilityLabel(loc.t("meetings.trim.restoreInterval", times))
                        }
                        .padding(.horizontal, 8)
                    }
                }
            }
            .frame(height: CGFloat(min(cuts.count, 3)) * 32)
        }
        .padding(10)
        .background(theme.insetBackground, in: RoundedRectangle(cornerRadius: theme.buttonCornerRadius))
        .disabled(operation != nil)
    }

    private func timeField(_ key: String, text: Binding<String>) -> some View {
        let title = loc.t(key)
        return HStack(spacing: 6) {
            Text(title)
                .font(theme.captionFont)
                .foregroundStyle(theme.textSecondary)
            ThemedTextField(placeholder: title, text: text)
                .accessibilityLabel(title)
                .monospacedDigit()
                .frame(width: 100)
        }
    }

    private func select(_ range: Range<TimeInterval>) {
        guard operation == nil else { return }
        startText = Self.timeText(range.lowerBound)
        endText = Self.timeText(range.upperBound)
    }

    private func edit(removing cuts: [Range<TimeInterval>]) -> MeetingEditPlan? {
        try? MeetingEditPlan(sourceDuration: meeting.duration, removing: cuts)
    }

    private func apply(_ cuts: [Range<TimeInterval>]) {
        stopPreview()
        failure = nil
        self.cuts = cuts
    }

    private func time(_ text: String) -> TimeInterval? {
        let text = text.trimmingCharacters(in: .whitespaces)
        let parts = text.replacingOccurrences(of: ",", with: ".").split(separator: ":", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count), let last = parts.last,
              let seconds = Double(last), seconds >= 0, seconds.isFinite else { return nil }
        guard parts.count > 1 else { return seconds }
        guard seconds < 60, let minutes = Int(parts[parts.count - 2]), minutes >= 0 else { return nil }
        guard parts.count == 3 else { return Double(minutes) * 60 + seconds }
        guard minutes < 60, let hours = Int(parts[0]), hours >= 0 else { return nil }
        return Double(hours) * 3600 + Double(minutes) * 60 + seconds
    }

    private static func timeText(_ value: TimeInterval) -> String {
        let milliseconds = Int((value * 1000).rounded())
        let seconds = milliseconds / 1000
        let fraction = milliseconds % 1000
        return TranscriptMerger.timestamp(Double(seconds)) + (fraction == 0 ? "" : String(format: ".%03d", fraction))
    }

    private var isPlayingSelection: Bool {
        if case .selection = preview { return true }
        return false
    }

    private func playSelection() {
        if isPlayingSelection {
            stopPreview()
            return
        }
        guard let selection else { return }
        stopPreview()
        do {
            try playback.load(meeting: meeting, store: model.meetingStore)
            guard selection.lowerBound < playback.duration else { throw MeetingPlaybackError.noAudio }
            failure = nil
            playback.seek(to: selection.lowerBound)
            playback.play()
            preview = .selection(end: selection.upperBound)
        } catch {
            failure = loc.t("meetings.error.playback.noAudio")
        }
    }

    private func playResult() {
        if preview == .result {
            stopPreview()
            return
        }
        guard operation == nil, !cuts.isEmpty else { return }
        stopPreview()
        operation = .preparingPreview
        failure = nil
        Task {
            defer { operation = nil }
            let id = UUID()
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SlovoPreview-\(id.uuidString)")
            previewFolder = folder
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
                let tracks = try await model.meetingStore.renderTrimmedAudio(of: meeting.id, removing: cuts, to: folder)
                try playback.load(id: id, microphone: tracks.microphone, system: tracks.system)
                playback.play()
                preview = .result
            } catch MeetingTrimError.noMedia {
                stopPreview()
                failure = loc.t("meetings.error.playback.noAudio")
            } catch {
                stopPreview()
                failure = loc.t("meetings.trim.previewError", error.localizedDescription)
            }
        }
    }

    private func stopSelectionPreview() {
        if isPlayingSelection { stopPreview() }
    }

    private func stopPreview() {
        playback.stop()
        preview = nil
        if let folder = previewFolder {
            try? FileManager.default.removeItem(at: folder)
            previewFolder = nil
        }
    }

    private func save() {
        guard operation == nil, !cuts.isEmpty, plan != nil else { return }
        stopPreview()
        operation = .saving
        failure = nil
        Task {
            defer { operation = nil }
            do {
                let copy = try await model.meetingStore.trimmedCopy(of: meeting.id, removing: cuts,
                                                                     title: loc.t("meetings.trim.copyTitle", meeting.title))
                dismiss()
                model.selectMeeting(copy)
            } catch MeetingTrimError.noMedia {
                failure = loc.t("meetings.trim.noMedia")
            } catch MeetingTrimError.invalidRange {
                failure = loc.t("meetings.trim.invalidRange")
            } catch MeetingTrimError.videoExportFailed {
                failure = loc.t("meetings.trim.videoError")
            } catch {
                failure = loc.t("meetings.trim.saveError", error.localizedDescription)
            }
        }
    }
}

private struct MeetingEditTimeline: View {
    @Environment(\.theme) private var theme
    let duration: TimeInterval
    let cuts: [Range<TimeInterval>]
    let selection: Range<TimeInterval>?
    let playhead: TimeInterval?
    let select: (Range<TimeInterval>) -> Void

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .leading) {
                Rectangle().fill(theme.accent.opacity(0.25))
                ForEach(cuts, id: \.self) { cut in
                    Rectangle()
                        .fill(theme.destructive.opacity(0.35))
                        .overlay {
                            Canvas { context, size in
                                var lines = Path()
                                for x in stride(from: -size.height, to: size.width, by: 6) {
                                    lines.move(to: CGPoint(x: x, y: size.height))
                                    lines.addLine(to: CGPoint(x: x + size.height, y: 0))
                                }
                                context.stroke(lines, with: .color(theme.destructive.opacity(0.55)))
                            }
                            .clipped()
                        }
                        .frame(width: span(cut, width: width))
                        .offset(x: position(cut.lowerBound, width: width))
                }
                if let selection {
                    Rectangle()
                        .strokeBorder(theme.accent, lineWidth: 2)
                        .frame(width: span(selection, width: width))
                        .offset(x: position(selection.lowerBound, width: width))
                }
                if let playhead {
                    Rectangle()
                        .fill(theme.textPrimary)
                        .frame(width: 2)
                        .offset(x: min(width - 2, position(playhead, width: width)))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: theme.buttonCornerRadius))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .local).onChanged { value in
                guard width > 0 else { return }
                let a = min(max(value.startLocation.x / width, 0), 1) * duration
                let b = min(max(value.location.x / width, 0), 1) * duration
                if a != b { select(min(a, b)..<max(a, b)) }
            })
        }
        .frame(height: 36)
        .accessibilityHidden(true)
    }

    private func span(_ range: Range<TimeInterval>, width: CGFloat) -> CGFloat {
        position(range.upperBound - range.lowerBound, width: width)
    }

    private func position(_ time: TimeInterval, width: CGFloat) -> CGFloat {
        CGFloat(time / duration) * width
    }
}
