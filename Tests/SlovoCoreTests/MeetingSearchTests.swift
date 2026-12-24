import Foundation
import XCTest
@testable import SlovoCore

/// The search above the meeting list: what it matches, the snippet and the line it opens.
final class MeetingSearchTests: XCTestCase {
    private func meeting(title: String = "Встреча", highlights: [MeetingHighlight] = []) -> MeetingRecord {
        let segments = [
            TranscriptSegment(start: 0, end: 4, speaker: .me, text: "Добрый день, начнём.", speakerID: "s1"),
            TranscriptSegment(start: 10, end: 14, speaker: .me, text: "Нужен ЧЁРНЫЙ телескоп.", speakerID: "s2"),
            TranscriptSegment(start: 20, end: 24, speaker: .me, text: "Договорились.", speakerID: "s1")
        ]
        return MeetingRecord(title: title, duration: 30, status: .transcribed, segments: segments, speakers: [
            MeetingSpeaker(id: "s1", track: .microphone, number: 1, colorIndex: 0),
            MeetingSpeaker(id: "s2", track: .microphone, number: 2, displayName: "Алёна", colorIndex: 1)
        ], highlights: highlights)
    }

    private func hit(_ query: String, in meeting: MeetingRecord) -> MeetingSearchHit? {
        MeetingSearch.hits(for: query, in: [meeting], language: .ru)?.first
    }

    func testFindsTheLineIgnoringCaseAndYo() {
        let meeting = meeting()
        for query in ["черный", "Чёрный", "  ТЕЛЕСКОП чёрн "] {
            XCTAssertEqual(hit(query, in: meeting), MeetingSearchHit(meetingID: meeting.id, snippet: "Нужен ЧЁРНЫЙ телескоп.",
                                                                     segment: 1), query)
        }
        XCTAssertNil(hit("черный микроскоп", in: meeting))
    }

    func testFindsTitlesSpeakerNamesAndNotes() {
        let titled = meeting(title: "Ремонт планетария")
        XCTAssertEqual(hit("планетарий".dropLast().description, in: titled),
                       MeetingSearchHit(meetingID: titled.id, snippet: nil, segment: nil))

        XCTAssertEqual(hit("алена", in: titled)?.segment, 1)
        XCTAssertEqual(hit("алена", in: titled)?.snippet, "Алёна: Нужен ЧЁРНЫЙ телескоп.")
        XCTAssertEqual(hit("спикер 1", in: titled)?.segment, 0)

        let noted = meeting(highlights: [MeetingHighlight(time: 21, note: "Срок — пятница", source: .recording)])
        XCTAssertEqual(hit("пятница", in: noted), MeetingSearchHit(meetingID: noted.id, snippet: "Срок — пятница", segment: 2))
    }

    func testALongLineIsCutAroundTheMatch() throws {
        var long = meeting()
        long.segments[0].text = String(repeating: "слово ", count: 60) + "маяк" + String(repeating: " слово", count: 60)
        let snippet = try XCTUnwrap(hit("маяк", in: long)?.snippet)
        XCTAssertTrue(snippet.contains("маяк"))
        XCTAssertTrue(snippet.hasPrefix("…") && snippet.hasSuffix("…"))
        XCTAssertLessThan(snippet.count, 80)
    }

    /// The section filter decides which meetings are passed in; the search adds none and
    /// keeps their order.
    func testSearchesOnlyTheGivenMeetingsInTheirOrder() {
        let first = meeting(), second = meeting(), other = meeting(title: "Телескоп")
        XCTAssertEqual(MeetingSearch.hits(for: "телескоп", in: [second, first])?.map(\.meetingID), [second.id, first.id])
        XCTAssertFalse(MeetingSearch.hits(for: "телескоп", in: [first])?.contains { $0.meetingID == other.id } ?? true)
        XCTAssertEqual(MeetingSearch.hits(for: "микроскоп", in: [first, second]), [])
        XCTAssertNil(MeetingSearch.hits(for: "  …", in: [first]), "nothing to search for")
    }
}
