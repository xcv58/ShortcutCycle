import AppKit
import KeyboardShortcuts
import SwiftUI
import XCTest
#if canImport(ShortcutCycleCore)
import ShortcutCycleCore
#endif
@testable import ShortcutCycle

@MainActor
final class MenuBarViewTests: XCTestCase {
    #if DEBUG
    func testScreenshotUsesProductionBrandingWithoutChangingDevOrTestFlight() throws {
        let capture = AppPresentation.screenshot
        XCTAssertEqual(capture.channel.applicationName, "ShortcutCycle")
        XCTAssertNil(capture.channel.titleKey)
        let icon = try XCTUnwrap(capture.icon)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(icon.tiffRepresentation)))
        XCTAssertEqual(bitmap.pixelsWide, 56)
        XCTAssertEqual(bitmap.pixelsHigh, 56)
        XCTAssertEqual(bitmap.colorAt(x: 0, y: 0)?.alphaComponent, 0)
        XCTAssertEqual(bitmap.colorAt(x: 28, y: 28)?.alphaComponent, 1)
        XCTAssertEqual(AppPresentation.running(.development).channel.applicationName, "ShortcutCycle Dev")
        XCTAssertEqual(AppPresentation.running(.testFlightBeta).channel.titleKey, "TestFlight Beta")
    }
    #endif

    private func apps(_ count: Int) -> [AppItem] {
        (0..<count).map { AppItem(bundleIdentifier: "org.example.app\($0)", name: "App \($0)") }
    }

    func testSavedAppearanceAppliesOnWindowAttachmentAndFollowsChanges() throws {
        let view = WindowAppearanceApplier.AppearanceView()
        view.colorScheme = .dark
        let window = NSWindow()
        let content = try XCTUnwrap(window.contentView)
        content.addSubview(view)
        XCTAssertEqual(window.appearance?.name, .darkAqua)

        view.colorScheme = .light
        XCTAssertEqual(window.appearance?.name, .aqua)

        view.colorScheme = nil
        XCTAssertNil(window.appearance)
    }

    func testRunningCountsCoverTheWholeGroup() {
        let items = apps(20)
        let group = AppGroup(name: "Everything", apps: items)
        var running = Set(items.suffix(9).map(\.bundleIdentifier))
        running.insert("org.example.unrelated")
        let initial = MenuBarGroupSummary(group: group, runningBundleIDs: running)
        XCTAssertEqual(initial.fraction, "9/20")
        XCTAssertEqual(initial.description(language: "en"), "9 of 20 running")

        running.insert(items[0].bundleIdentifier)
        let launched = MenuBarGroupSummary(group: group, runningBundleIDs: running)
        XCTAssertEqual(launched.fraction, "10/20")

        let stopped = MenuBarGroupSummary(group: group, runningBundleIDs: [])
        XCTAssertEqual(stopped.fraction, "0/20")
    }

    func testEmptySingleAndDisabledGroups() {
        var group = AppGroup(name: "Test", isEnabled: false)
        let empty = MenuBarGroupSummary(group: group, runningBundleIDs: [])
        XCTAssertEqual(empty.fraction, "—")
        XCTAssertEqual(empty.description(language: "en"), "No apps in this group yet.")

        let items = apps(2)
        group.addApp(items[0])
        let single = MenuBarGroupSummary(group: group, runningBundleIDs: [items[0].bundleIdentifier])
        XCTAssertEqual(single.fraction, "1/1")
        group.addApp(items[1])
        let pair = MenuBarGroupSummary(group: group, runningBundleIDs: [items[1].bundleIdentifier])
        XCTAssertEqual(pair.fraction, "1/2")
    }

    func testRunningValuesAndEditLabelsAreLocalized() {
        let items = apps(12)
        let summary = MenuBarGroupSummary(group: AppGroup(name: "Writing", apps: items),
                                          runningBundleIDs: Set(items.prefix(5).map(\.bundleIdentifier)))
        for language in LanguageManager.shared.supportedLanguages {
            let value = summary.description(language: language.code)
            XCTAssertTrue(value.contains("5") && value.contains("12"), language.code)
            XCTAssertFalse(value.contains("%"), language.code)
            let edit = String(format: "Edit %@".localized(language: language.code), "Writing")
            XCTAssertTrue(edit.contains("Writing"), language.code)
        }
    }

    func testListHasANonzeroInitialHeightAndStopsAtTenRows() {
        XCTAssertGreaterThan(MenuBarLayout.listHeight(groupCount: 0), 0)
        XCTAssertEqual(MenuBarLayout.listHeight(groupCount: 1), MenuBarLayout.rowHeight)
        XCTAssertEqual(MenuBarLayout.listHeight(groupCount: 10), 10 * MenuBarLayout.rowHeight)
        XCTAssertEqual(MenuBarLayout.listHeight(groupCount: 50), MenuBarLayout.listHeight(groupCount: 10))
    }

    func testCompactShortcutKeepsEveryModifierAndOnlyAbbreviatesSpace() {
        let modifiers: NSEvent.ModifierFlags = [.control, .option, .shift, .command]
        let space = KeyboardShortcuts.Shortcut(.space, modifiers: modifiers)
        XCTAssertEqual(space.compactGroupLabel, "⌃⌥⇧⌘␣")
        let function = KeyboardShortcuts.Shortcut(.f20, modifiers: modifiers)
        XCTAssertEqual(function.compactGroupLabel, function.description)
    }

    func testDeleteConfirmationKeepsItsTargetWhenMenuSelectionChanges() async throws {
        let suite = "MenuBarDeletionTests-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = GroupStore(userDefaults: defaults, autoBackupEnabled: false)
        let original = try XCTUnwrap(store.selectedGroup)
        let other = try XCTUnwrap(store.groups.first { $0.id != original.id })
        // A hosted test can have another Settings window listening on the default center.
        let center = NotificationCenter()
        let view = MainView(notificationCenter: center)
            .environmentObject(store)
            .environmentObject(LocaleObserver())
            .defaultAppStorage(defaults)
        let host = NSHostingController(rootView: view)
        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 1000, height: 600),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.contentViewController = host
        defer {
            if let sheet = window.attachedSheet { window.endSheet(sheet) }
            window.orderOut(nil)
            window.contentViewController = nil
        }
        window.orderBack(nil)
        host.view.layoutSubtreeIfNeeded()
        center.post(name: .deleteGroupRequested, object: nil)

        func deleteButton(in view: NSView) -> NSButton? {
            if let button = view as? NSButton, button.hasDestructiveAction { return button }
            return view.subviews.lazy.compactMap { deleteButton(in: $0) }.first
        }
        for _ in 0..<80 {
            if let content = window.attachedSheet?.contentView, deleteButton(in: content) != nil { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        let content = try XCTUnwrap(window.attachedSheet?.contentView)
        let delete = try XCTUnwrap(deleteButton(in: content))
        // The menu can still open a different group while the sheet is visible.
        store.selectedGroupId = other.id
        host.view.layoutSubtreeIfNeeded()
        delete.performClick(nil)
        XCTAssertFalse(store.groups.contains { $0.id == original.id })
        XCTAssertEqual(store.selectedGroup?.id, other.id)
    }

    func testEditingADisabledGroupAndSwitchingItOnAreIndependent() async throws {
        // Ask SwiftUI to publish the virtual accessibility nodes in this test process.
        let app = NSApplication.shared
        let key = "AXEnhancedUserInterface" as NSString
        let read = NSSelectorFromString("accessibilityAttributeValue:")
        let write = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        let previous = app.perform(read, with: key)?.takeUnretainedValue() as? NSNumber
        _ = app.perform(write, with: NSNumber(value: true), with: key)
        defer { _ = app.perform(write, with: previous ?? NSNumber(value: false), with: key) }

        let suite = "MenuBarViewTests-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = GroupStore(userDefaults: defaults, autoBackupEnabled: false)
        let first = try XCTUnwrap(store.groups.first)
        var second = try XCTUnwrap(store.groups.last)
        second.name = "Research, writing and reference materials"
        second.isEnabled = false
        second.apps = apps(20)
        store.updateGroup(second)
        let shortcut = KeyboardShortcuts.Shortcut(.space, modifiers: [.control, .option, .shift, .command])
        UserDefaults.standard.register(defaults: [
            "KeyboardShortcuts_" + second.shortcutName.rawValue: String(decoding: try JSONEncoder().encode(shortcut), as: UTF8.self)
        ])
        var opened: [URLSettingsTab?] = []
        let menu = MenuBarView(selectedLanguage: "en", openSettings: { opened.append($0) })
        let host = NSHostingController(rootView: menu.environmentObject(store))
        let panel = NSPanel(contentRect: NSRect(x: -20000, y: -20000, width: 384, height: 260), styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.hidesOnDeactivate = false
        panel.contentViewController = host
        panel.setContentSize(host.view.fittingSize)
        panel.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        panel.orderBack(nil)
        defer { panel.orderOut(nil); panel.contentViewController = nil }
        host.view.layoutSubtreeIfNeeded()

        // SwiftUI's virtual nodes implement the accessibility selectors, but
        // some do not declare conformance to NSAccessibilityProtocol.
        func control(_ label: String) async throws -> AnyObject {
            func find(_ node: AnyObject) -> AnyObject? {
                if node.accessibilityLabel?() == label { return node }
                for child in node.accessibilityChildren?() ?? [] {
                    if let match = find(child as AnyObject) { return match }
                }
                return nil
            }
            for _ in 0..<40 {
                if let match = find(host.view) { return match }
                try await Task.sleep(for: .milliseconds(25))
            }
            return try XCTUnwrap(find(host.view), "Missing menu control: \(label)")
        }

        let edit = try await control("Edit \(second.name)")
        XCTAssertEqual(edit.accessibilityRole?(), NSAccessibility.Role.button)
        let node = try XCTUnwrap(edit as? NSObject)
        let value = try XCTUnwrap(node.perform(NSSelectorFromString("accessibilityValue"))?.takeUnretainedValue() as? String)
        XCTAssertTrue(value.contains(ShortcutDisplayFormatter.formattedShortcut(shortcut)))
        XCTAssertEqual(edit.accessibilityPerformPress?(), true)
        XCTAssertEqual(store.selectedGroupId, second.id)
        XCTAssertEqual(opened, [.groups])
        XCTAssertFalse(try XCTUnwrap(store.selectedGroup).isEnabled)

        store.selectedGroupId = first.id
        let toggle = try await control(second.name)
        XCTAssertEqual(toggle.accessibilityPerformPress?(), true)
        XCTAssertTrue(try XCTUnwrap(store.groups.last).isEnabled)
        XCTAssertEqual(store.selectedGroupId, first.id)
        XCTAssertEqual(opened, [.groups])
    }
}
