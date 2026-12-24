import Foundation

/// One copy of the user's data in a single JSON file.
///
/// Automatic copies hold hand-made data only: dictation history in them would outlive the
/// retention setting and "Delete all history". Only a copy the user saves has `history`.
public struct SlovoBackup: Codable, Equatable, Sendable {
    static let kind = "slovo-backup"
    static let currentFormat = 1

    var kind = SlovoBackup.kind
    var format = SlovoBackup.currentFormat
    public var createdAt: Date
    public var dictionary: [DictionaryItem]
    public var snippets: [Snippet]
    public var notes: [Note]
    public var appCategories: [AppCategoryAssignment]
    var settings: BackupSettings
    /// Nil in automatic copies.
    public var history: [HistoryEntry]?

    /// Reads and checks a whole copy. Throws a localized message for a file that is damaged,
    /// is not a copy of Slovo's data or comes from a newer version.
    public static func load(from url: URL) throws -> SlovoBackup {
        struct Header: Decodable {
            var kind: String
            var format: Int
        }
        do {
            let data = try Data(contentsOf: url)
            let header = try JSONDecoder().decode(Header.self, from: data)
            if header.kind == kind, header.format > currentFormat {
                throw SlovoError(CoreStrings.string("storage.backup.error.newer", table: .storage))
            }
            guard header.kind == kind, header.format == currentFormat else {
                throw SlovoError(CoreStrings.string("storage.backup.error.unreadable", table: .storage))
            }
            return try JSONDecoder().decode(SlovoBackup.self, from: data)
        } catch let error as SlovoError {
            throw error
        } catch {
            SlovoLog.logger("Backup").error("Unreadable copy: \(String(describing: error), privacy: .private)")
            throw SlovoError(CoreStrings.string("storage.backup.error.unreadable", table: .storage))
        }
    }

    /// Entries a copy can hold: no recordings, so nothing that is only a recording.
    static func withoutAudio(_ entries: [HistoryEntry]) -> [HistoryEntry] {
        entries.compactMap { entry in
            guard !entry.text.isEmpty || !entry.rawText.isEmpty else { return nil }
            var entry = entry
            entry.audioFileName = nil
            return entry
        }
    }
}

/// The settings a copy carries.
///
/// Left out, so restoring keeps what this Mac has: retention periods (a shorter one would
/// delete data, a longer one would keep more than the user allows now), access for AI
/// assistants, screen recording, the Inbox import, which can take clips off a connected
/// phone, and whether this Mac was set up. Suggestions the user dismissed are left out
/// because they quote dictations. The microphone is carried: one that is not connected
/// falls back to the system input.
struct BackupSettings: Codable, Equatable, Sendable {
    enum Value: Codable, Equatable, Sendable {
        case bool(Bool)
        case number(Double)
        case text(String)
        case shortcut(HotkeyShortcut)

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let value = try? container.decode(Bool.self) {
                self = .bool(value)
            } else if let value = try? container.decode(Double.self) {
                self = .number(value)
            } else if let value = try? container.decode(String.self) {
                self = .text(value)
            } else {
                self = .shortcut(try container.decode(HotkeyShortcut.self))
            }
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case let .bool(value): try container.encode(value)
            case let .number(value): try container.encode(value)
            case let .text(value): try container.encode(value)
            case let .shortcut(value): try container.encode(value)
            }
        }
    }

    enum Kind {
        case bool, integer, seconds, text, shortcut
    }

    static let kinds: [String: Kind] = {
        var kinds: [String: Kind] = [
            SettingsKey.appLanguage: .text,
            SettingsKey.dictationKey: .text,
            SettingsKey.handsFreeEnabled: .bool,
            SettingsKey.escapeCancels: .bool,
            SettingsKey.maxHandsFreeSeconds: .seconds,
            SettingsKey.pasteLastShortcut: .shortcut,
            SettingsKey.audioMessageShortcut: .shortcut,
            SettingsKey.microphoneUID: .text,
            SettingsKey.languageMode: .text,
            SettingsKey.dictationOutputMode: .text,
            SettingsKey.russianEngine: .text,
            SettingsKey.englishEngine: .text,
            SettingsKey.meetingEngine: .text,
            SettingsKey.englishHelper: .text,
            SettingsKey.accurateMixedDictation: .bool,
            SettingsKey.idleUnloadMinutes: .integer,
            SettingsKey.appearance: .text,
            SettingsKey.showFlowBarWhenIdle: .bool,
            SettingsKey.soundsEnabled: .bool,
            SettingsKey.showInDock: .bool,
            SettingsKey.showMenuBarIcon: .bool,
            SettingsKey.recordSystemAudio: .bool,
            SettingsKey.recordMicrophone: .bool,
            SettingsKey.speakerSeparation: .bool,
            SettingsKey.expectedSpeakers: .integer,
            SettingsKey.highlightShortcut: .shortcut,
            SettingsKey.microphoneShortcut: .shortcut,
            SettingsKey.removeFillers: .bool,
            SettingsKey.removeRepetitions: .bool,
            // These belong to the dictionary's content: they say which bundled words it has.
            SettingsKey.dictionarySeeded: .bool,
            SettingsKey.dictionarySeedVersion: .integer
        ]
        for category in AppCategory.allCases {
            kinds[SettingsKey.style(for: category)] = .text
        }
        return kinds
    }()

    private(set) var values: [String: Value]

    init(current settings: AppSettings) {
        let defaults = settings.defaults
        // These two have a default of their own, unknown to `registrationDefaults`.
        values = [
            SettingsKey.pasteLastShortcut: .shortcut(settings.pasteLastShortcut),
            SettingsKey.dictionarySeedVersion: .number(Double(settings.dictionarySeedVersion))
        ]
        for (key, kind) in Self.kinds where defaults.object(forKey: key) != nil {
            switch kind {
            case .bool:
                values[key] = .bool(defaults.bool(forKey: key))
            case .integer, .seconds:
                values[key] = .number(defaults.double(forKey: key))
            case .text:
                values[key] = defaults.string(forKey: key).map(Value.text)
            case .shortcut:
                if let shortcut = defaults.data(forKey: key).flatMap({ try? JSONDecoder().decode(HotkeyShortcut.self, from: $0) }) {
                    values[key] = .shortcut(shortcut)
                }
            }
        }
    }

    /// Refuses a known setting with a value of the wrong kind; settings this version does not
    /// know, or never restores, are dropped.
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let stored = try container.decode([String: AnySetting].self)
        values = [:]
        for (key, setting) in stored {
            guard let kind = Self.kinds[key] else { continue }
            guard let value = setting.value, Self.isValid(value, for: kind) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unexpected value of \(key)")
            }
            values[key] = value
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(values)
    }

    func apply(to defaults: UserDefaults) {
        for (key, value) in values {
            switch value {
            case let .bool(value): defaults.set(value, forKey: key)
            case let .number(value):
                if Self.kinds[key] == .integer {
                    defaults.set(Int(value), forKey: key)
                } else {
                    defaults.set(value, forKey: key)
                }
            case let .text(value): defaults.set(value, forKey: key)
            case let .shortcut(value): defaults.set(try? JSONEncoder().encode(value), forKey: key)
            }
        }
    }

    private static func isValid(_ value: Value, for kind: Kind) -> Bool {
        switch (kind, value) {
        case (.bool, .bool), (.text, .text), (.shortcut, .shortcut): return true
        case let (.integer, .number(number)): return Int32(exactly: number) != nil
        case let (.seconds, .number(number)): return (1...86_400).contains(number)
        default: return false
        }
    }

    /// A setting of any shape, so one from a newer version does not stop the reading.
    private struct AnySetting: Decodable {
        let value: Value?

        init(from decoder: Decoder) throws {
            value = try? Value(from: decoder)
        }
    }
}

/// Copies of the user's data: one a day in `Backups/<yyyy-MM-dd>/`, one before every restore,
/// and the ones the user saves elsewhere.
@MainActor
public final class BackupStore {
    /// A copy in the `Backups` folder.
    public struct AutomaticCopy: Equatable, Sendable {
        public let url: URL
        public let date: Date
        /// Made just before a restore, to undo it.
        public let isBeforeRestore: Bool
    }

    nonisolated static let dailyCopiesKept = 7
    nonisolated static let copiesBeforeRestoreKept = 3
    nonisolated static let fileName = "slovo-backup.json"
    private static let checkInterval: Duration = .seconds(3600)

    private let directories: AppDirectories
    private let settings: AppSettings
    private let dictionary: DictionaryStore
    private let snippets: SnippetStore
    private let notes: NoteStore
    private let categories: AppCategoryStore
    private let history: HistoryStore
    private var task: Task<Void, Never>?
    private let logger = SlovoLog.logger("Backup")

    public init(directories: AppDirectories, settings: AppSettings, dictionary: DictionaryStore, snippets: SnippetStore,
                notes: NoteStore, categories: AppCategoryStore, history: HistoryStore) {
        self.directories = directories
        self.settings = settings
        self.dictionary = dictionary
        self.snippets = snippets
        self.notes = notes
        self.categories = categories
        self.history = history
    }

    // MARK: - Automatic copies

    /// Makes today's copy if there is none, now and then as days change, until `stop()`.
    public func start() {
        stop()
        task = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await self?.makeDailyCopy()
                } catch {
                    self?.logger.error("No copy for today: \(error.localizedDescription, privacy: .public)")
                }
                try? await Task.sleep(for: Self.checkInterval)
            }
        }
    }

    public func stop() {
        task?.cancel()
        task = nil
    }

    func makeDailyCopy(now: Date = Date()) async throws {
        let name = Self.folderName(now, beforeRestore: false)
        let file = directories.backupsFolder.appendingPathComponent(name).appendingPathComponent(Self.fileName)
        guard !FileManager.default.fileExists(atPath: file.path) else { return }
        let backup = current(includingHistory: false, now: now)
        let folder = directories.backupsFolder
        try await Task.detached(priority: .utility) {
            try Self.write(backup, to: file)
            Self.removeOldCopies(in: folder)
        }.value
    }

    /// Newest first.
    public func automaticCopies() -> [AutomaticCopy] {
        Self.copies(in: directories.backupsFolder)
    }

    // MARK: - Copies the user saves and restores

    /// Writes everything a copy can hold, dictation history without audio included.
    public func saveCopy(to url: URL) async throws {
        let backup = current(includingHistory: true, now: Date())
        try await Task.detached(priority: .userInitiated) {
            try Self.write(backup, to: url)
        }.value
    }

    /// The dictations a restore would add: not in the history now and still within the
    /// current retention period.
    public func historyToAdd(from backup: SlovoBackup, now: Date = Date()) -> [HistoryEntry] {
        let known = Set(history.entries.map(\.id))
        let missing = Self.unique(SlovoBackup.withoutAudio(backup.history ?? [])).filter { !known.contains($0.id) }
        let expired = Set(RetentionCleaner.expiredEntryIDs(missing, keep: settings.keepHistory, now: now))
        return missing.filter { !expired.contains($0.id) }
    }

    /// Replaces the dictionary, snippets, notes, app categories and settings with the copy's,
    /// after saving the current ones in `Backups`. History only gains entries, so nothing in
    /// it needs saving and no copy in `Backups` ever holds dictations.
    ///
    /// The live stores take the new values and write them at once, which also replaces any
    /// save they had waiting. If one cannot be written, all of them go back.
    public func restore(_ backup: SlovoBackup, now: Date = Date()) throws {
        let previous = current(includingHistory: false, now: now)
        let previousHistory = history.entries
        let added = historyToAdd(from: backup, now: now)
        let folder = directories.backupsFolder
        try Self.write(previous, to: folder.appendingPathComponent(Self.folderName(now, beforeRestore: true))
            .appendingPathComponent(Self.fileName))
        Self.removeOldCopies(in: folder)
        do {
            try dictionary.replaceAll(Self.unique(backup.dictionary))
            try snippets.replaceAll(Self.unique(backup.snippets))
            try notes.replaceAll(Self.unique(backup.notes))
            try categories.replaceAll(backup.appCategories)
            if !added.isEmpty {
                try history.replaceAll(previousHistory + added)
            }
        } catch {
            logger.error("Restore failed: \(error.localizedDescription, privacy: .public)")
            // A store that cannot be written now keeps the old value and retries by itself.
            try? dictionary.replaceAll(previous.dictionary)
            try? snippets.replaceAll(previous.snippets)
            try? notes.replaceAll(previous.notes)
            try? categories.replaceAll(previous.appCategories)
            if !added.isEmpty {
                try? history.replaceAll(previousHistory)
            }
            throw SlovoError(CoreStrings.string("storage.backup.error.restoreFailed", table: .storage))
        }
        backup.settings.apply(to: settings.defaults)
    }

    func current(includingHistory: Bool, now: Date) -> SlovoBackup {
        SlovoBackup(createdAt: now, dictionary: dictionary.items, snippets: snippets.snippets, notes: notes.notes,
                    appCategories: categories.assignments, settings: BackupSettings(current: settings),
                    history: includingHistory ? SlovoBackup.withoutAudio(history.entries) : nil)
    }

    // MARK: - Files

    private nonisolated static func write(_ backup: SlovoBackup, to url: URL) throws {
        try JSONFile<SlovoBackup>(url: url).save(backup)
    }

    /// The first of the items that share an id; stores and lists expect one of each.
    private static func unique<Item: Identifiable>(_ items: [Item]) -> [Item] {
        var seen = Set<Item.ID>()
        return items.filter { seen.insert($0.id).inserted }
    }

    private nonisolated static let beforeRestorePrefix = "before-restore-"

    private nonisolated static func formatter(beforeRestore: Bool) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = beforeRestore ? "yyyy-MM-dd-HHmmss-SSS" : "yyyy-MM-dd"
        return formatter
    }

    private nonisolated static func folderName(_ date: Date, beforeRestore: Bool) -> String {
        (beforeRestore ? beforeRestorePrefix : "") + formatter(beforeRestore: beforeRestore).string(from: date)
    }

    /// The date in a folder name this store gave; nil for anything else in `Backups`, which
    /// is then neither listed nor removed.
    private nonisolated static func date(ofFolder name: String, beforeRestore: Bool) -> Date? {
        guard name.hasPrefix(beforeRestorePrefix) == beforeRestore else { return nil }
        let stamp = beforeRestore ? String(name.dropFirst(beforeRestorePrefix.count)) : name
        guard let date = formatter(beforeRestore: beforeRestore).date(from: stamp),
              folderName(date, beforeRestore: beforeRestore) == name else { return nil }
        return date
    }

    private nonisolated static func copies(in folder: URL) -> [AutomaticCopy] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.compactMap { name -> AutomaticCopy? in
            let url = folder.appendingPathComponent(name).appendingPathComponent(fileName)
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            for beforeRestore in [false, true] {
                if let date = date(ofFolder: name, beforeRestore: beforeRestore) {
                    return AutomaticCopy(url: url, date: date, isBeforeRestore: beforeRestore)
                }
            }
            return nil
        }
        .sorted { $0.date > $1.date }
    }

    private nonisolated static func removeOldCopies(in folder: URL) {
        let copies = copies(in: folder)
        let old = copies.filter { !$0.isBeforeRestore }.dropFirst(dailyCopiesKept)
            + copies.filter(\.isBeforeRestore).dropFirst(copiesBeforeRestoreKept)
        for copy in old {
            do {
                try FileManager.default.removeItem(at: copy.url.deletingLastPathComponent())
            } catch {
                SlovoLog.logger("Backup").error("Could not remove an old copy: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}
