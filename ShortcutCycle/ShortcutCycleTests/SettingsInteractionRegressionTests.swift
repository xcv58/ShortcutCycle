import AppKit
import KeyboardShortcuts
import ServiceManagement
import SwiftUI
import XCTest
#if canImport(ShortcutCycleCore)
@testable import ShortcutCycleCore
#endif
@testable import ShortcutCycle

@MainActor
final class SettingsInteractionRegressionTests: XCTestCase {
    func testExternalRenameUpdatesFieldAndPreservesUnrelatedChangesOnTyping() async throws {
        let suite = "SettingsRenameRegression-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = GroupStore(userDefaults: defaults, autoBackupEnabled: false)
        let group = try XCTUnwrap(store.groups.first)
        let host = NSHostingController(rootView:
            GroupEditView(groupId: group.id, runningAppCandidatesProvider: { _ in [] }).environmentObject(store)
        )
        let window = NSWindow(contentViewController: host)
        window.setContentSize(NSSize(width: 720, height: 520))
        defer { window.contentViewController = nil }
        host.view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(150))

        func nameField(in view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable { return field }
            return view.subviews.compactMap { nameField(in: $0) }.first
        }
        let field = try XCTUnwrap(nameField(in: host.view))
        XCTAssertEqual(field.stringValue, group.name)
        XCTAssertTrue(window.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        let added = AppItem(bundleIdentifier: "example.New", name: "New")
        store.addApp(added, to: group.id)
        store.renameGroup(group, newName: "From sidebar")
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(editor.string, "From sidebar")
        editor.insertText("!", replacementRange: NSRange(location: (editor.string as NSString).length, length: 0))
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(store.groups.first?.name, "From sidebar!")
        XCTAssertEqual(store.groups.first?.apps, [added])
    }

    func testReadingLoginStatusNeverChangesSystemRegistration() async throws {
        let center = NotificationCenter()
        var systemStatus = SMAppService.Status.notRegistered
        var writes: [Bool] = []
        let manager = LaunchAtLoginManager(
            readStatus: { systemStatus },
            writeStatus: { writes.append($0); systemStatus = $0 ? .enabled : .notRegistered },
            notificationCenter: center
        )
        systemStatus = .enabled
        center.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(manager.isEnabled)
        XCTAssertTrue(writes.isEmpty)

        systemStatus = .notRegistered
        manager.refreshStatus()
        XCTAssertFalse(manager.enabledBinding.wrappedValue)
        manager.enabledBinding.wrappedValue = true
        manager.setEnabled(true)
        XCTAssertEqual(writes, [true])
        XCTAssertTrue(manager.isEnabled)
    }

    func testPendingApprovalIsAlreadyRegisteredAndCanBeCanceled() {
        var systemStatus = SMAppService.Status.requiresApproval
        var writes: [Bool] = []
        let manager = LaunchAtLoginManager(
            readStatus: { systemStatus },
            writeStatus: { writes.append($0); systemStatus = $0 ? .requiresApproval : .notRegistered },
            notificationCenter: NotificationCenter()
        )
        XCTAssertEqual(manager.status, .requiresApproval)
        XCTAssertFalse(manager.isEnabled)
        manager.setEnabled(true)
        manager.refreshStatus()
        XCTAssertEqual(manager.status, .requiresApproval)
        XCTAssertTrue(writes.isEmpty)
        manager.setEnabled(false)
        XCTAssertEqual(writes, [false])
        XCTAssertEqual(manager.status, .notRegistered)
        systemStatus = .notFound
        manager.refreshStatus()
        manager.setEnabled(false)
        XCTAssertEqual(manager.status, .notFound)
        XCTAssertEqual(writes, [false])
    }

    func testSuggestionRowQueriesAvailabilityOncePerRender() {
        for input: [KeyboardShortcuts.Shortcut] in [[], [.init(.f18)]] {
            var queries = 0
            let row = ShortcutSuggestionRow(suggestions: {
                queries += 1
                return input
            }, onSelect: { _ in })
            _ = row.body
            XCTAssertEqual(queries, 1)
        }
    }

    func testSetSettingURLBacksUpAChangedPreferenceWithoutGroupEdits() throws {
        let suite = "SettingsURLBackup-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let files = IsolatedAppSupportFileManager()
        let currentHUD = UserDefaults.standard.object(forKey: "showHUD")
        defer {
            if let currentHUD { UserDefaults.standard.set(currentHUD, forKey: "showHUD") }
            else { UserDefaults.standard.removeObject(forKey: "showHUD") }
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: files.appSupportURL)
        }
        UserDefaults.standard.set(true, forKey: "showHUD")
        let store = GroupStore(userDefaults: defaults, backupDebounceInterval: 0, fileManager: files)
        let before = try Set(files.contentsOfDirectory(at: store.backupDirectory, includingPropertiesForKeys: nil))
        let url = try XCTUnwrap(URL(string: "shortcutcycle://set-setting?key=hud&value=false"))
        ShortcutCycleURLRouter.handle(url, store: store)
        let after = try Set(files.contentsOfDirectory(at: store.backupDirectory, includingPropertiesForKeys: nil))
        let newFiles = after.subtracting(before)
        XCTAssertEqual(newFiles.count, 1)
        let backup = try XCTUnwrap(newFiles.first)
        let snapshot = try SettingsExport.validate(data: Data(contentsOf: backup)).get()
        XCTAssertEqual(snapshot.settings?.showHUD, false)
        XCTAssertEqual(snapshot.groups.map(\.id), store.groups.map(\.id))
    }

    func testImportedConflictingGroupAssignmentsUseFrenchErrorMessage() {
        let error = SettingsExportError.conflictingShortcutAssignments
        XCTAssertEqual(SettingsExportError.message(for: error, language: "fr"),
                       "Plusieurs raccourcis différents sont attribués au même groupe.")
    }

    func testURLRestoreConfirmationUsesSelectedFrenchLanguageAndFilename() {
        _ = NSApplication.shared
        let filename = "Nightly.json"
        let alert = ShortcutCycleURLRouter.restoreConfirmation(filename: filename, language: "fr")
        XCTAssertEqual(alert.messageText, "Restaurer la sauvegarde ?")
        XCTAssertEqual(alert.buttons.map(\.title), ["Restaurer", "Annuler"])
        XCTAssertTrue(alert.informativeText.contains("Restaurer à partir de Nightly.json"))
        let warning = "This will replace all current groups and settings with the selected backup. This action cannot be undone."
        XCTAssertTrue(alert.informativeText.contains(warning.localized(language: "fr")))
        XCTAssertFalse(alert.informativeText.contains(warning))
    }

    func testRecorderAccessibilityValueMatchesSavedChordAndLocalizedPlaceholder() async throws {
        // SwiftUI creates its virtual AX elements when an accessibility client
        // requests the enhanced UI of this test process.
        let app = NSApplication.shared
        let key = "AXEnhancedUserInterface" as NSString
        let read = NSSelectorFromString("accessibilityAttributeValue:")
        let write = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        let previous = app.perform(read, with: key)?.takeUnretainedValue() as? NSNumber
        _ = app.perform(write, with: NSNumber(value: true), with: key)
        defer { _ = app.perform(write, with: previous ?? NSNumber(value: false), with: key) }
        let recorderName = KeyboardShortcuts.Name("SettingsRecorderAX-\(UUID())")
        let shortcut = KeyboardShortcuts.Shortcut(.f18, modifiers: [.control, .shift])
        // A process-local default exercises the recorder without registering any global hotkey.
        UserDefaults.standard.register(defaults: [
            "KeyboardShortcuts_" + recorderName.rawValue: String(decoding: try JSONEncoder().encode(shortcut), as: UTF8.self)
        ])
        let emptyName = KeyboardShortcuts.Name("SettingsEmptyRecorderAX-\(UUID())")
        let host = NSHostingController(rootView: VStack {
            LocalizedKeyboardShortcutRecorder(name: recorderName, selectedLanguage: "fr", onRecord: { _ in .accepted })
            LocalizedKeyboardShortcutRecorder(name: emptyName, selectedLanguage: "fr", onRecord: { _ in .accepted })
        }.frame(width: 250, height: 140))
        let panel = NSPanel(contentRect: NSRect(x: -20000, y: -20000, width: 250, height: 140),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.hidesOnDeactivate = false
        panel.contentViewController = host
        panel.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        panel.orderBack(nil)
        defer { panel.orderOut(nil); panel.contentViewController = nil }
        host.view.layoutSubtreeIfNeeded()

        func attribute(_ node: NSObject, _ name: String) -> AnyObject? {
            let selector = NSSelectorFromString(name)
            guard node.responds(to: selector) else { return nil }
            return node.perform(selector)?.takeUnretainedValue()
        }
        func recorderValues(in node: NSObject) -> [String] {
            if attribute(node, "accessibilityLabel") as? String == "Keyboard Shortcut".localized(language: "fr"),
               let value = attribute(node, "accessibilityValue") as? String {
                return [value]
            }
            let children = attribute(node, "accessibilityChildren") as? [NSObject] ?? []
            return children.flatMap(recorderValues)
        }
        // SwiftUI installs the virtual accessibility nodes on a later run-loop turn.
        for _ in 0..<40 where recorderValues(in: host.view).count < 2 {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(Set(recorderValues(in: host.view)), [
            ShortcutDisplayFormatter.formattedShortcut(shortcut), "No shortcut".localized(language: "fr")
        ])
    }
}
