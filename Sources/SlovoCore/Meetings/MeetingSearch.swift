import Foundation

/// Where a meeting matched a search: one snippet, and the transcript line to open.
public struct MeetingSearchHit: Equatable, Sendable {
    public let meetingID: UUID
    /// Nil when only the title matched, which the list shows anyway.
    public let snippet: String?
    /// The first segment of the matching line; nil when there is no line to scroll to.
    public let segment: Int?
}

/// Finds meetings by title, transcript, speaker names and notes of important moments.
/// Words are matched the way `search_meetings` matches them for Claude: ignoring case, with
/// ё read as е, and all of them within one title, line, name or note.
public enum MeetingSearch {
    /// Characters kept on each side of the match, so it stays visible in a narrow row.
    static let snippetRadius = 32

    /// One hit per matching meeting, in the order given; nil when the query has no words.
    /// Reads every transcript, so call it when the query or the meetings change. Stops
    /// early, with the hits so far, when the calling task is cancelled.
    public static func hits(for query: String, in meetings: [MeetingRecord],
                            language: AppLanguage? = nil) -> [MeetingSearchHit]? {
        let words = MCPSearch.words(query)
        guard !words.isEmpty else { return nil }
        var hits: [MeetingSearchHit] = []
        for meeting in meetings {
            if Task.isCancelled { break }
            if let hit = hit(in: meeting, words: words, language: language) {
                hits.append(hit)
            }
        }
        return hits
    }

    /// What was said says the most about a match, so a line wins over a note, a note over a
    /// speaker's name and a name over the title.
    private static func hit(in meeting: MeetingRecord, words: [String], language: AppLanguage?) -> MeetingSearchHit? {
        func matches(_ text: String) -> Bool {
            MCPSearch.matches(MCPSearch.normalized(text), words: words)
        }
        func snippet(_ text: String) -> String {
            MCPSearch.snippet(text, words: words, radius: snippetRadius)
        }

        let lines = TranscriptMerger.lines(for: meeting)
        if let line = lines.first(where: { matches($0.text) }) {
            return MeetingSearchHit(meetingID: meeting.id, snippet: snippet(line.text), segment: line.segmentIndices.first)
        }
        for highlight in meeting.highlights {
            guard let note = highlight.note, matches(note) else { continue }
            let line = lines.first { $0.highlightIDs.contains(highlight.id) }
            return MeetingSearchHit(meetingID: meeting.id, snippet: snippet(note), segment: line?.segmentIndices.first)
        }
        for speaker in meeting.effectiveSpeakers {
            let name = TranscriptMerger.speakerLabel(speaker, in: meeting, language: language)
            guard matches(name) else { continue }
            let line = lines.first { $0.speakerID == speaker.id }
            return MeetingSearchHit(meetingID: meeting.id, snippet: snippet(line.map { "\(name): \($0.text)" } ?? name),
                                    segment: line?.segmentIndices.first)
        }
        return matches(meeting.title) ? MeetingSearchHit(meetingID: meeting.id, snippet: nil, segment: nil) : nil
    }
}
