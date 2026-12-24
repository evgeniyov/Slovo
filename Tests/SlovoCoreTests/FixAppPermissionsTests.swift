import XCTest
@testable import SlovoCore

/// Which permission buttons ask macOS first. Asking is what lists Slovo in the privacy
/// panes; a pane opened before Slovo ever asked does not show it at all.
@MainActor
final class FixAppPermissionsTests: XCTestCase {
    func testPermissionsWithARequestAPIAskBeforeOpeningSettings() {
        XCTAssertTrue(Permissions.asksThroughRequest(.microphone))
        XCTAssertTrue(Permissions.asksThroughRequest(.accessibility))
        XCTAssertTrue(Permissions.asksThroughRequest(.inputMonitoring))
        XCTAssertTrue(Permissions.asksThroughRequest(.screenRecording))
    }

    func testSystemAudioRecordingOnlyOpensSettings() {
        // macOS has no request call for it; the first meeting's tap makes the system ask.
        XCTAssertFalse(Permissions.asksThroughRequest(.systemAudioRecording))
    }

    func testEveryPermissionHasASettingsPane() {
        for kind in PermissionKind.allCases {
            XCTAssertNotNil(Permissions.settingsURL(for: kind), "\(kind)")
        }
    }

    func testPastePermissionIsNamedAsThisMacOSNamesIt() throws {
        func key(_ major: Int, _ minor: Int) -> String {
            Permissions.nameKey(for: .accessibility,
                                osVersion: OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: 0))
        }
        XCTAssertEqual(key(14, 4), "accessibility")
        XCTAssertEqual(key(27, 2), "accessibility")
        XCTAssertEqual(key(27, 3), "protectionOverride")
        XCTAssertEqual(key(28, 0), "protectionOverride")
        let new = OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0)
        XCTAssertEqual(Permissions.nameKey(for: .microphone, osVersion: new), "microphone")

        for (language, name) in ["ru": "Обход защиты системы и приложений", "en": "System & App Protection Override"] {
            let strings = try appStrings(language)
            XCTAssertEqual(strings["permission." + key(27, 3)], name)
            XCTAssertNotNil(strings["permission." + key(27, 2)])
        }
    }

    /// The Flow bar line does not name the section and fits its 48 characters.
    func testFlowBarPastePermissionLinesAreShort() throws {
        for language in ["ru", "en"] {
            let strings = try appStrings(language)
            for key in ["flowbar.copied.accessibility", "flowbar.error.accessibility"] {
                let line = try XCTUnwrap(strings[key])
                XCTAssertLessThanOrEqual(line.count, 48, line)
                XCTAssertNil(line.range(of: "универсальн|accessibility", options: [.regularExpression, .caseInsensitive]), line)
            }
        }
    }

    func testActiveMicrophoneIsTheChosenOneOrTheSystemInput() {
        let a = AudioInputDevice(uid: "a", name: "A"), b = AudioInputDevice(uid: "b", name: "B")
        func active(_ chosen: String, _ system: String?) -> AudioInputDevice? {
            AudioInputDevice.active(chosenUID: chosen, defaultUID: system, in: [a, b])
        }
        XCTAssertEqual(active("", "b"), b)
        XCTAssertEqual(active("a", "b"), a)
        XCTAssertEqual(active("unplugged", "b"), b)
        XCTAssertNil(active("", "unknown"))
        XCTAssertNil(active("", nil))
    }

    private func appStrings(_ language: String) throws -> [String: String] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Slovo/Resources/\(language).lproj/Localizable.strings")
        return try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: String])
    }
}
