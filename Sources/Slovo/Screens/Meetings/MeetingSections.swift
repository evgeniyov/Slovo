import SlovoCore
import SwiftUI

struct MeetingSectionPicker: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var loc: Localizer
    @Environment(\.theme) private var theme
    @State private var isCreating = false

    var body: some View {
        let options: [(MeetingSectionFilter, String)] = [
            (.all, loc.t("meetings.sections.all")),
            (.unfiled, loc.t("meetings.sections.unfiled"))
        ] + model.meetingStore.sections.map { (.section($0.id), $0.name) }
        let selection = model.meetingSectionFilter
        let current = options.first { $0.0 == selection }?.1 ?? loc.t("meetings.sections.all")
        HStack(spacing: 6) {
            MenuButton(entries: {
                options.map { filter, title in
                    .action(title, isChecked: filter == selection) { model.meetingSectionFilter = filter }
                }
            }) {
                HStack(spacing: 6) {
                    Image(systemName: "folder")
                    Text(current)
                        .lineLimit(1)
                        .frame(maxWidth: 190, alignment: .leading)
                        .fixedSize(horizontal: true, vertical: false)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                }
                .font(theme.bodyFont)
                .foregroundStyle(theme.secondaryButtonText)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(theme.secondaryButtonBackground, in: RoundedRectangle(cornerRadius: theme.buttonCornerRadius))
            }
            .accessibilityLabel(loc.t("meetings.sections.title"))
            .accessibilityValue(current)
            IconButton(symbol: "folder.badge.plus", help: loc.t("meetings.sections.new")) {
                isCreating = true
            }
        }
        .sheet(isPresented: $isCreating) {
            AppRoot(model: model) {
                NewMeetingSectionSheet()
            }
        }
    }
}

struct MoveMeetingButton: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var loc: Localizer
    @Environment(\.theme) private var theme
    let meeting: MeetingRecord

    var body: some View {
        let sections = model.meetingStore.sections
        let current = sections.first { $0.id == meeting.sectionID }
        let title = loc.t("meetings.sections.move")
        if !sections.isEmpty {
            MenuButton(entries: {
                [.action(loc.t("meetings.sections.unfiled"), isChecked: current == nil) {
                    model.moveMeeting(meeting.id, to: nil)
                }] + sections.map { section in
                    .action(section.name, isChecked: section.id == current?.id) {
                        model.moveMeeting(meeting.id, to: section.id)
                    }
                }
            }) {
                Image(systemName: "tray.and.arrow.down")
                    .foregroundStyle(theme.textSecondary)
                    .frame(width: 28, height: 28)
            }
            .accessibilityLabel(title)
            .accessibilityValue(current?.name ?? loc.t("meetings.sections.unfiled"))
            .help(current.map { loc.t("meetings.sections.current", $0.name) } ?? title)
        }
    }
}

struct NewMeetingSectionSheet: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var loc: Localizer
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var failure: String?

    var body: some View {
        SheetContainer(title: loc.t("meetings.sections.new")) {
            VStack(alignment: .leading, spacing: 10) {
                ThemedTextField(placeholder: loc.t("meetings.sections.name"), text: $name, onSubmit: create)
                    .accessibilityLabel(loc.t("meetings.sections.name"))
                if let failure {
                    InlineNotice(symbol: "exclamationmark.triangle", text: failure, tone: .destructive)
                }
            }
        } footer: {
            Spacer()
            Button(loc.t("common.cancel")) { dismiss() }
                .buttonStyle(SecondaryButtonStyle())
                .keyboardShortcut(.cancelAction)
            Button(loc.t("meetings.sections.create"), action: create)
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private func create() {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        do {
            try model.createMeetingSection(name)
            dismiss()
        } catch {
            failure = loc.t("meetings.sections.saveError", error.localizedDescription)
        }
    }
}
