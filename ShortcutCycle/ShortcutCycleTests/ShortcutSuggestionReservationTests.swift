import AppKit
import KeyboardShortcuts
import SwiftUI
import XCTest
#if canImport(ShortcutCycleCore)
@testable import ShortcutCycleCore
#endif
@testable import ShortcutCycle

@MainActor
final class ShortcutSuggestionReservationTests: IsolatedShortcutDefaultsTestCase {
    private let first = KeyboardShortcuts.Shortcut(.f18)
    private let second = KeyboardShortcuts.Shortcut(.f19)

    override func setUpWithError() throws {
        try super.setUpWithError()
        _ = NSApplication.shared
    }

    func testRepeatedRendersReuseOnlyTheCurrentGroupsSystemReservations() {
        let a = UUID()
        let b = UUID()
        var reads = 0
        let reservations = ShortcutSuggestionReservations {
            reads += 1
            return reads == 1 ? [self.first] : [self.second]
        }

        XCTAssertEqual(reservations.suggestions(from: [], for: a), [])
        XCTAssertEqual(reads, 0)
        XCTAssertEqual(reservations.suggestions(from: [first, second], for: a), [second])
        // Candidates can change independently of macOS reservations.
        XCTAssertEqual(reservations.suggestions(from: [first], for: a), [])
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(reservations.suggestions(from: [first, second], for: b), [first])
        XCTAssertEqual(reservations.suggestions(from: [first, second], for: b), [first])
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(reservations.suggestions(from: [first, second], for: a), [first])
        XCTAssertEqual(reads, 3)
    }

    func testFailedReadRetriesAndSuccessfulEmptyReadIsReused() {
        let id = UUID()
        var reads = 0
        let reservations = ShortcutSuggestionReservations {
            reads += 1
            return reads == 1 ? nil : []
        }
        for _ in 0..<3 {
            XCTAssertEqual(reservations.suggestions(from: [first], for: id), [first])
        }
        XCTAssertEqual(reads, 2)
    }

    func testAssignmentRechecksSystemAndRefreshesSuggestionsAfterRejectionAndSuccess() {
        let group = AppGroup(name: "Test")
        var reserved = Set<KeyboardShortcuts.Shortcut>()
        var reads = 0
        let reservations = ShortcutSuggestionReservations {
            reads += 1
            return reserved
        }

        XCTAssertEqual(reservations.suggestions(from: [first, second], for: group.id), [first, second])
        reserved = [first]
        XCTAssertEqual(
            reservations.rejection(for: first, group: group, groups: [group]),
            .conflict(ShortcutAssignmentConflict(shortcut: first, owner: .appCommand(titleKey: "macOS")))
        )
        XCTAssertEqual(reservations.suggestions(from: [first, second], for: group.id), [second])
        XCTAssertEqual(reads, 2)

        reserved = [second]
        XCTAssertNil(reservations.rejection(for: first, group: group, groups: [group]))
        XCTAssertEqual(reservations.suggestions(from: [first, second], for: group.id), [first])
        XCTAssertEqual(reads, 3)
    }

    func testNewGroupConflictAndClearingSkipSystemValidationAndDiscardSnapshot() {
        let group = AppGroup(name: "Test")
        let other = AppGroup(name: "Other")
        var reads = 0
        let reservations = ShortcutSuggestionReservations {
            reads += 1
            return []
        }
        XCTAssertEqual(reservations.suggestions(from: [first], for: group.id), [first])
        KeyboardShortcuts.setShortcut(first, for: other.shortcutName)
        XCTAssertEqual(
            reservations.rejection(for: first, group: group, groups: [group, other]),
            .conflict(ShortcutAssignmentConflict(shortcut: first, owner: .group(id: other.id, name: other.name)))
        )
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(reservations.suggestions(from: [second], for: group.id), [second])
        XCTAssertEqual(reads, 2)
        XCTAssertNil(reservations.rejection(for: nil, group: group, groups: [group, other]))
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(reservations.suggestions(from: [second], for: group.id), [second])
        XCTAssertEqual(reads, 3)
    }

    func testHostedEditorSkipsRenameAndRecencyButRefreshesOnActivationAndShortcutChanges() throws {
        let suite = "ShortcutSuggestionTests-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = GroupStore(userDefaults: defaults, autoBackupEnabled: false)
        let group = try XCTUnwrap(store.groups.first)
        let app = AppItem(bundleIdentifier: "test.app", name: "Test")
        store.addApp(app, to: group.id)
        let center = NotificationCenter()
        var reads = 0
        func editor() -> some View {
            // Let SwiftUI retain the state object when the split view replaces its root.
            GroupShortcutEditor(
                group: store.groups[0],
                notificationCenter: center,
                reservations: ShortcutSuggestionReservations {
                    reads += 1
                    return []
                }
            )
            .environmentObject(store)
        }

        let host = NSHostingView(rootView: editor())
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 650, height: 300),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView = host
        defer { window.contentView = nil }
        func render() {
            host.layoutSubtreeIfNeeded()
            _ = host.fittingSize
            window.layoutIfNeeded()
        }
        render()
        XCTAssertEqual(reads, 1)
        store.renameGroup(group, newName: "Renamed")
        host.rootView = editor()
        render()
        store.updateLastActiveApp(bundleId: app.bundleIdentifier, for: group.id)
        store.updateMRUOrder(
            activatedId: app.bundleIdentifier,
            activatedBundleId: app.bundleIdentifier,
            for: group.id,
            liveItemIds: [app.bundleIdentifier]
        )
        host.rootView = editor()
        render()
        XCTAssertEqual(reads, 1)

        let events = [NSApplication.didBecomeActiveNotification, .shortcutsNeedUpdate, .settingsWindowShortcutDidChange]
        for (index, event) in events.enumerated() {
            center.post(name: event, object: nil)
            render()
            XCTAssertEqual(reads, index + 2, "Expected one fresh read after \(event)")
        }
    }
}
