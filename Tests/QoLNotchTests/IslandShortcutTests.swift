import XCTest
import AppKit
import Carbon.HIToolbox
@testable import QoLNotch

final class IslandShortcutTests: XCTestCase {
    func testDefaultOpensHomeWithControlOptionSpace() {
        let shortcut = IslandShortcut.default
        XCTAssertTrue(shortcut.enabled)
        XCTAssertEqual(shortcut.keyCode, UInt32(kVK_Space))
        XCTAssertEqual(shortcut.modifiers, UInt32(controlKey | optionKey))
        XCTAssertEqual(shortcut.tab, .home)
        XCTAssertEqual(shortcut.display, "⌃⌥Space")
        XCTAssertTrue(shortcut.hasRequiredModifier)
    }

    func testModifierConversionDropsUnrelatedFlags() {
        let flags = NSEvent.ModifierFlags([.control, .option, .shift, .command, .capsLock])
        let carbon = IslandShortcut.carbonModifiers(from: flags)
        XCTAssertEqual(carbon, UInt32(controlKey | optionKey | shiftKey | cmdKey))
    }

    func testTypingAndShiftOnlyCannotBeGlobalShortcuts() {
        let typing = IslandShortcut(
            enabled: true, keyCode: UInt32(kVK_ANSI_A), modifiers: 0, label: "A", tab: .home
        )
        let shiftOnly = IslandShortcut(
            enabled: true, keyCode: UInt32(kVK_ANSI_A), modifiers: UInt32(shiftKey), label: "A", tab: .home
        )
        XCTAssertFalse(typing.hasRequiredModifier)
        XCTAssertFalse(shiftOnly.hasRequiredModifier)
    }

    func testSettingsRoundTrip() {
        let suiteName = "IslandShortcutTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        var shortcut = IslandShortcut.default
        shortcut.enabled = false
        shortcut.keyCode = UInt32(kVK_ANSI_J)
        shortcut.modifiers = UInt32(cmdKey | shiftKey)
        shortcut.label = "J"
        shortcut.tab = .clipboard
        shortcut.save(to: defaults)

        let restored = IslandShortcut(defaults: defaults)
        XCTAssertEqual(restored, shortcut)
        XCTAssertEqual(restored.display, "⇧⌘J")
    }
}
