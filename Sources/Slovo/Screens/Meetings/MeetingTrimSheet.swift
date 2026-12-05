import SlovoCore
import SwiftUI

struct MeetingTrimSheet: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var loc: Localizer
    @Environment(\.theme) private var theme
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.dismiss) private var dismiss
    @StateObject private var playback = MeetingPlayback()
    @State private var startText = "00:00"
    @State private var endText: String
    @State private var previewEnd: TimeInterval?
    @State private var isSaving = false
    @State private var failure: String?
    let meeting: MeetingRecord

    init(meeting: MeetingRecord) {
        self.meeting = meeting
        _endText = State(initialValue: Self.timeText(meeting.duration))
    }

    private var range: Range<TimeInterval>? {
        let endTime = endText == Self.timeText(meeting.duration) ? meeting.duration : time(endText)
        guard let start = time(startText), let end = endTime,
              start >= 0, start < end, end <= meeting.duration else { return nil }
        return start..<end
    }

    var body: some View {
        SheetContainer(title: loc.t("meetings.trim.action")) {
            VStack(alignment: .leading, spacing: 12) {
                Text(loc.t("meetings.trim.detail"))
                    .font(theme.bodyFont)
                    .foregroundStyle(theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 8) {
                    bound("meetings.trim.start", text: $startText, fallback: 0)
                    bound("meetings.trim.end", text: $endText, fallback: meeting.duration)
                }
                .disabled(isSaving)
                HStack(spacing: 10) {
                    if meeting.hasAudio {
                        Button(action: togglePreview) {
                            Label(loc.t(previewEnd == nil ? "meetings.trim.preview" : "meetings.trim.stopPreview"),
                                  systemImage: previewEnd == nil ? "play.fill" : "stop.fill")
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        .disabled(range == nil || isSaving)
                    }
                    Spacer()
                    Text(range.map { loc.t("meetings.trim.length", Self.timeText($0.upperBound - $0.lowerBound)) }
                         ?? loc.t("meetings.trim.invalidRange"))
                        .font(theme.captionFont.monospacedDigit())
                        .foregroundStyle(theme.textSecondary)
                }
                if let failure {
                    InlineNotice(symbol: "exclamationmark.triangle", text: failure, tone: .destructive)
                }
            }
        } footer: {
            if isSaving {
                ProgressView().controlSize(.small)
            }
            Spacer()
            Button(loc.t("common.cancel")) { dismiss() }
                .buttonStyle(SecondaryButtonStyle())
                .keyboardShortcut(.cancelAction)
                .disabled(isSaving)
            Button(loc.t("meetings.trim.save"), action: save)
                .buttonStyle(PrimaryButtonStyle())
                .disabled(isSaving || range == nil)
        }
        .interactiveDismissDisabled(isSaving)
        .onAppear { model.meetingPlayback.pause() }
        .onDisappear { stopPreview() }
        .onChange(of: startText) { _, _ in stopPreview() }
        .onChange(of: endText) { _, _ in stopPreview() }
        .task(id: previewEnd) {
            guard let end = previewEnd else { return }
            while !Task.isCancelled {
                if !playback.isPlaying || playback.currentTime() >= end {
                    stopPreview()
                    return
                }
                try? await Task.sleep(for: .milliseconds(30))
            }
        }
    }

    private func bound(_ key: String, text: Binding<String>, fallback: TimeInterval) -> some View {
        let title = loc.t(key)
        let position = Binding(
            get: { min(max(time(text.wrappedValue) ?? fallback, 0), meeting.duration) },
            set: { text.wrappedValue = Self.timeText($0) }
        )
        return HStack(spacing: 12) {
            Text(title)
                .frame(width: 58, alignment: .leading)
            if isSnapshot {
                ThemedProgressBar(fraction: position.wrappedValue / meeting.duration)
            } else {
                Slider(value: position, in: 0...meeting.duration) { Text(title) }
                    .labelsHidden()
            }
            ThemedTextField(placeholder: title, text: text)
                .accessibilityLabel(title)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 100)
        }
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

    private func togglePreview() {
        if previewEnd != nil {
            stopPreview()
            return
        }
        guard let range else { return }
        do {
            try playback.load(meeting: meeting, store: model.meetingStore)
            guard range.lowerBound < playback.duration else {
                throw MeetingPlaybackError.noAudio
            }
            failure = nil
            playback.seek(to: range.lowerBound)
            playback.play()
            previewEnd = range.upperBound
        } catch {
            failure = loc.t("meetings.error.playback.noAudio")
        }
    }

    private func stopPreview() {
        playback.pause()
        previewEnd = nil
    }

    private func save() {
        guard !isSaving, let range else { return }
        stopPreview()
        isSaving = true
        failure = nil
        Task {
            defer { isSaving = false }
            do {
                let copy = try await model.meetingStore.trimmedCopy(of: meeting.id, from: range.lowerBound,
                                                                     to: range.upperBound,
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
