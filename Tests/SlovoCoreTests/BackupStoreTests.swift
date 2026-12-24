import Foundation
import XCTest
@testable import SlovoCore

/// Daily copies, copies the user saves, and restoring either into the live stores.
@MainActor
final class BackupStoreTests: XCTestCase {
    /// The stores of one Slovo, in a folder and defaults of its own.
    @MainActor
    private struct App {
        let directories: AppDirectories
        let settings: AppSettings
        let dictionary: DictionaryStore
        let snippets: SnippetStore
        let notes: NoteStore
        let categories: AppCategoryStore
        let history: HistoryStore
        let backups: BackupStore

        init(base: URL, defaults: UserDefaults) {
            directories = AppDirectories(base: base)
            settings = AppSettings(defaults: defaults)
            settings.registerDefaults()
            dictionary = DictionaryStore(directories: directories)
            snippets = SnippetStore(directories: directories)
            notes = NoteStore(directories: directories)
            categories = AppCategoryStore(directories: directories)
            history = HistoryStore(directories: directories)
            backups = BackupStore(directories: directories, settings: settings, dictionary: dictionary, snippets: snippets,
                                  notes: notes, categories: categories, history: history)
        }
    }

    private let day: TimeInterval = 86_400
    private var temporary = FileManager.default.temporaryDirectory
    private var suites: [String] = []

    override func setUp() async throws {
        temporary = FileManager.default.temporaryDirectory
            .appendingPathComponent("SlovoBackupTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() async throws {
        for suite in suites { UserDefaults().removePersistentDomain(forName: suite) }
        try? FileManager.default.setAttributes([.posixPermissions: 0o755],
                                               ofItemAtPath: temporary.appendingPathComponent("a").path)
        try? FileManager.default.removeItem(at: temporary)
    }

    // MARK: - Automatic copies

    func testDailyCopyIsMadeOnceADayAndSevenAreKept() async throws {
        let app = try makeApp("a")
        app.dictionary.add(.term("first"))
        let start = Date(timeIntervalSince1970: 1_789_000_000)
        try await app.backups.makeDailyCopy(now: start)
        app.dictionary.add(.term("second"))
        try await app.backups.makeDailyCopy(now: start.addingTimeInterval(60))
        XCTAssertEqual(try SlovoBackup.load(from: app.backups.automaticCopies()[0].url).dictionary.map(\.text), ["first"])

        // Not a copy's name: neither counted nor removed.
        let foreign = app.directories.backupsFolder.appendingPathComponent("2020-01-01 mine", isDirectory: true)
        try FileManager.default.createDirectory(at: foreign, withIntermediateDirectories: true)
        for index in 1...8 {
            try await app.backups.makeDailyCopy(now: start.addingTimeInterval(Double(index) * day))
        }
        let copies = app.backups.automaticCopies()
        XCTAssertEqual(copies.count, 7)
        XCTAssertEqual(copies.map(\.date), copies.map(\.date).sorted(by: >))
        XCTAssertEqual(try SlovoBackup.load(from: XCTUnwrap(copies.last).url).createdAt, start.addingTimeInterval(2 * day))
        XCTAssertTrue(FileManager.default.fileExists(atPath: foreign.path))
    }

    /// "Delete all history" promises that the dictations are gone, so `Backups` never has them.
    func testNothingInBackupsHoldsDictations() async throws {
        let app = try makeApp("a")
        app.history.add(entry("совершенно секретно"))
        let saved = temporary.appendingPathComponent("saved.json")
        try await app.backups.saveCopy(to: saved)
        try await app.backups.makeDailyCopy()
        try app.backups.restore(SlovoBackup.load(from: saved))

        XCTAssertEqual(app.backups.automaticCopies().count, 2)
        for copy in app.backups.automaticCopies() {
            XCTAssertNil(try SlovoBackup.load(from: copy.url).history)
            XCTAssertFalse(try String(contentsOf: copy.url, encoding: .utf8).contains("секретно"))
        }
    }

    // MARK: - Restoring

    func testSavedCopyRestoresEverythingOnAnotherMac() async throws {
        let old = try makeApp("a")
        old.dictionary.add(.replacement(from: "гитхаб", to: "GitHub"))
        old.snippets.add(Snippet(trigger: "адрес", expansion: "улица"))
        old.notes.create(text: "заметка")
        old.categories.setCategory(.work, for: AppIdentity(bundleID: "app", name: "App"))
        let dictation = entry("привет", audio: "2026-01-01/a.wav")
        old.history.add(dictation)
        old.history.add(entry("", audio: "2026-01-01/b.m4a"))
        old.settings.maxHandsFreeSeconds = 900
        old.settings.idleUnload = .never
        old.settings.soundsEnabled = false
        old.settings.pasteLastShortcut = HotkeyShortcut(keyCode: 7, modifiers: [.control])
        old.settings.microphoneUID = "headset"
        let url = temporary.appendingPathComponent("saved.json")
        try await old.backups.saveCopy(to: url)

        let new = try makeApp("b")
        try new.backups.restore(SlovoBackup.load(from: url))

        // Read again from disk: the live stores and their files agree.
        for app in [new, App(base: new.directories.base, defaults: new.settings.defaults)] {
            XCTAssertEqual(app.dictionary.items, old.dictionary.items)
            XCTAssertEqual(app.snippets.snippets, old.snippets.snippets)
            XCTAssertEqual(app.notes.notes, old.notes.notes)
            XCTAssertEqual(app.categories.assignments, old.categories.assignments)
            XCTAssertEqual(app.history.entries.map(\.id), [dictation.id])
            XCTAssertEqual(app.history.entries.map(\.audioFileName), [nil])
        }
        XCTAssertEqual(new.settings.maxHandsFreeSeconds, 900)
        XCTAssertEqual(new.settings.idleUnload, .never)
        XCTAssertFalse(new.settings.soundsEnabled)
        XCTAssertEqual(new.settings.pasteLastShortcut, old.settings.pasteLastShortcut)
        XCTAssertEqual(new.settings.microphoneUID, "headset")
    }

    func testRestoreKeepsThisMacsPrivacyChoicesAndSetup() async throws {
        let old = try makeApp("a")
        old.settings.keepHistory = .hours24
        old.settings.keepDictationAudio = .never
        old.settings.keepMeetingAudio = .afterTranscription
        old.settings.mcpEnabled = true
        old.settings.mcpWriteEnabled = true
        old.settings.recordScreen = true
        old.settings.inboxEnabled = true
        old.settings.onboardingCompleted = true
        let url = temporary.appendingPathComponent("saved.json")
        try await old.backups.saveCopy(to: url)

        let new = try makeApp("b")
        try new.backups.restore(SlovoBackup.load(from: url))

        XCTAssertEqual(new.settings.keepHistory, .forever)
        XCTAssertEqual(new.settings.keepDictationAudio, .days7)
        XCTAssertEqual(new.settings.keepMeetingAudio, .forever)
        XCTAssertFalse(new.settings.mcpEnabled)
        XCTAssertFalse(new.settings.mcpWriteEnabled)
        XCTAssertFalse(new.settings.recordScreen)
        XCTAssertFalse(new.settings.inboxEnabled)
        XCTAssertFalse(new.settings.onboardingCompleted)
    }

    /// A new setting must be sorted into one of the two groups.
    func testEverySettingIsEitherCopiedOrLeftOutOnPurpose() {
        let leftOut: Set<String> = [
            SettingsKey.keepHistory, SettingsKey.keepDictationAudio, SettingsKey.keepMeetingAudio,
            SettingsKey.mcpEnabled, SettingsKey.mcpMaxAgeDays, SettingsKey.mcpWriteEnabled,
            SettingsKey.recordScreen, SettingsKey.screenCaptureApp, SettingsKey.inboxEnabled,
            SettingsKey.onboardingCompleted, SettingsKey.dismissedBanners
        ]
        XCTAssertEqual(Set(AppSettings.registrationDefaults.keys).subtracting(BackupSettings.kinds.keys), leftOut)
    }

    func testRestoreSavesTheCurrentStateFirstSoItCanBeUndone() async throws {
        let app = try makeApp("a")
        app.notes.create(text: "старая")
        try await app.backups.makeDailyCopy()
        app.notes.create(text: "новая")
        let before = app.notes.notes

        try app.backups.restore(SlovoBackup.load(from: app.backups.automaticCopies()[0].url))
        XCTAssertEqual(app.notes.notes.map(\.text), ["старая"])

        let undo = try XCTUnwrap(app.backups.automaticCopies().first(where: \.isBeforeRestore))
        try app.backups.restore(SlovoBackup.load(from: undo.url))
        XCTAssertEqual(app.notes.notes, before)
    }

    func testPendingSaveDoesNotOverwriteRestoredData() async throws {
        let app = try makeApp("a")
        app.dictionary.add(.term("restored"))
        let copy = app.backups.current(includingHistory: false, now: Date())
        // This edit is still waiting for its delayed save when the restore runs.
        app.dictionary.add(.term("late"))
        try app.backups.restore(copy)
        try await Task.sleep(for: .milliseconds(800))
        XCTAssertEqual(DictionaryStore(directories: app.directories).items.map(\.text), ["restored"])
    }

    func testHistoryGainsMissingEntriesWithinTheCurrentRetentionPeriod() async throws {
        let app = try makeApp("a")
        let recent = entry("недавняя", age: day), old = entry("старая", age: 20 * day)
        app.history.add(recent)
        app.history.add(old)
        var copy = app.backups.current(includingHistory: true, now: Date())
        copy.history?.append(recent)
        app.history.deleteAll()
        let current = entry("сейчас", audio: "2026-01-01/c.wav")
        app.history.add(current)
        app.settings.keepHistory = .days7

        XCTAssertEqual(app.backups.historyToAdd(from: copy).map(\.id), [recent.id])
        try app.backups.restore(copy)
        XCTAssertEqual(app.history.entries.map(\.id), [current.id, recent.id])
        XCTAssertEqual(app.history.entries.first?.audioFileName, current.audioFileName)
    }

    func testFailedWriteLeavesEverythingAsItWas() async throws {
        let app = try makeApp("a")
        app.dictionary.add(.term("current"))
        app.notes.create(text: "текущая")
        for flush in [app.dictionary.flush, app.notes.flush] { try flush() }
        var copy = app.backups.current(includingHistory: false, now: Date())
        copy.dictionary = [.term("copied")]
        copy.notes = [Note(text: "из копии")]
        copy.settings = try JSONDecoder().decode(BackupSettings.self, from: Data(#"{"system.soundsEnabled": false}"#.utf8))
        // A folder in the way of notes.json: the dictionary is written before the notes fail.
        let notesFile = app.directories.notesFile
        try FileManager.default.removeItem(at: notesFile)
        try FileManager.default.createDirectory(at: notesFile.appendingPathComponent("x"), withIntermediateDirectories: true)

        XCTAssertThrowsError(try app.backups.restore(copy))
        XCTAssertEqual(app.dictionary.items.map(\.text), ["current"])
        XCTAssertEqual(app.notes.notes.map(\.text), ["текущая"])
        XCTAssertEqual(DictionaryStore(directories: app.directories).items.map(\.text), ["current"])
        XCTAssertTrue(app.settings.soundsEnabled)
    }

    // MARK: - Files that are not good copies

    func testDamagedForeignAndNewerFilesAreRefused() async throws {
        let app = try makeApp("a")
        app.dictionary.add(.term("слово"))
        app.history.add(entry("привет"))
        let url = temporary.appendingPathComponent("saved.json")
        try await app.backups.saveCopy(to: url)
        let good = try String(contentsOf: url, encoding: .utf8)
        XCTAssertNoThrow(try SlovoBackup.load(from: url))

        let unreadable = CoreStrings.string("storage.backup.error.unreadable", table: .storage)
        let newer = CoreStrings.string("storage.backup.error.newer", table: .storage)
        let bad: [(name: String, text: String, message: String)] = [
            ("cut short", String(good.dropLast(40)), unreadable),
            ("another JSON", #"{"name": "package", "version": 1}"#, unreadable),
            ("a bare list", "[]", unreadable),
            ("entry without a field", good.replacingOccurrences(of: #""rawText""#, with: #""raw""#), unreadable),
            ("setting of the wrong kind", good.replacingOccurrences(of: #""system.soundsEnabled" : true"#,
                                                                    with: #""system.soundsEnabled" : "yes""#), unreadable),
            ("absurd time limit", good.replacingOccurrences(of: #""dictation.maxHandsFreeSeconds" : 360"#,
                                                            with: #""dictation.maxHandsFreeSeconds" : 1e300"#), unreadable),
            ("newer format", good.replacingOccurrences(of: #""format" : 1"#, with: #""format" : 2"#), newer)
        ]
        for (name, text, message) in bad {
            XCTAssertNotEqual(text, good, name)
            try Data(text.utf8).write(to: url)
            XCTAssertThrowsError(try SlovoBackup.load(from: url), name) {
                XCTAssertEqual($0.localizedDescription, message, name)
            }
        }
    }

    // MARK: - Helpers

    private func makeApp(_ name: String) throws -> App {
        let suite = "slovo.tests.backup.\(UUID().uuidString)"
        suites.append(suite)
        return App(base: temporary.appendingPathComponent(name, isDirectory: true),
                   defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
    }

    private func entry(_ text: String, age: TimeInterval = 0, audio: String? = nil) -> HistoryEntry {
        HistoryEntry(date: Date().addingTimeInterval(-age), text: text, rawText: text, engineID: .gigaamRNNT,
                     languageMode: .mixed, appBundleID: nil, appName: nil, category: .other, duration: 1,
                     wordCount: 1, fixesCount: 0, audioFileName: audio)
    }
}
