import XCTest
import KeyboardShortcuts
#if canImport(ShortcutCycleCore)
@testable import ShortcutCycleCore
#else
@testable import ShortcutCycle
#endif

final class BackupDiffTests: XCTestCase {

    // MARK: - Helpers

    private func makeApp(_ bundleId: String, name: String? = nil) -> AppItem {
        AppItem(bundleIdentifier: bundleId, name: name ?? bundleId)
    }

    private func makeGroup(id: UUID = UUID(), name: String, apps: [AppItem] = []) -> AppGroup {
        AppGroup(id: id, name: name, apps: apps)
    }

    private func makeShortcut(_ keyCode: Int, _ modifiers: Int) -> ShortcutData {
        ShortcutData(carbonKeyCode: keyCode, carbonModifiers: modifiers)
    }

    private func makeExport(
        groups: [AppGroup],
        settings: AppSettings? = nil,
        shortcuts: [String: ShortcutData]? = nil
    ) -> SettingsExport {
        SettingsExport(groups: groups, settings: settings, shortcuts: shortcuts)
    }

    // MARK: - No Changes

    func testIdenticalSnapshotsHaveNoChanges() {
        let groupId = UUID()
        let app = makeApp("com.test.app", name: "Test")
        let groups = [makeGroup(id: groupId, name: "Group", apps: [app])]
        let settings = AppSettings(showHUD: true, showShortcutInHUD: true)

        let before = makeExport(groups: groups, settings: settings)
        let after = makeExport(groups: groups, settings: settings)

        let diff = BackupDiff.compute(before: before, after: after)

        XCTAssertFalse(diff.hasChanges)
        XCTAssertTrue(diff.settingChanges.isEmpty)
        XCTAssertTrue(diff.groupDiffs.allSatisfy { $0.status == .unchanged })
    }

    func testEmptySnapshotsHaveNoChanges() {
        let before = makeExport(groups: [])
        let after = makeExport(groups: [])

        let diff = BackupDiff.compute(before: before, after: after)

        XCTAssertFalse(diff.hasChanges)
        XCTAssertTrue(diff.groupDiffs.isEmpty)
        XCTAssertTrue(diff.settingChanges.isEmpty)
    }

    // MARK: - Group Additions

    func testAddedGroupDetected() {
        let before = makeExport(groups: [])
        let newGroup = makeGroup(name: "New Group", apps: [makeApp("com.app.a")])
        let after = makeExport(groups: [newGroup])

        let diff = BackupDiff.compute(before: before, after: after)

        XCTAssertTrue(diff.hasChanges)
        XCTAssertEqual(diff.groupDiffs.count, 1)
        XCTAssertEqual(diff.groupDiffs[0].status, .added)
        XCTAssertEqual(diff.groupDiffs[0].groupName, "New Group")
        XCTAssertEqual(diff.groupDiffs[0].appChanges.count, 1)
        XCTAssertEqual(diff.groupDiffs[0].appChanges[0].status, .added)
    }

    // MARK: - Group Removals

    func testRemovedGroupDetected() {
        let oldGroup = makeGroup(name: "Old Group", apps: [makeApp("com.app.a")])
        let before = makeExport(groups: [oldGroup])
        let after = makeExport(groups: [])

        let diff = BackupDiff.compute(before: before, after: after)

        XCTAssertTrue(diff.hasChanges)
        XCTAssertEqual(diff.groupDiffs.count, 1)
        XCTAssertEqual(diff.groupDiffs[0].status, .removed)
        XCTAssertEqual(diff.groupDiffs[0].groupName, "Old Group")
        XCTAssertEqual(diff.groupDiffs[0].appChanges.count, 1)
        XCTAssertEqual(diff.groupDiffs[0].appChanges[0].status, .removed)
    }

    // MARK: - Group Modifications

    func testGroupNameChangeDetected() {
        let groupId = UUID()
        let app = makeApp("com.app.a")
        let before = makeExport(groups: [makeGroup(id: groupId, name: "Old Name", apps: [app])])
        let after = makeExport(groups: [makeGroup(id: groupId, name: "New Name", apps: [app])])

        let diff = BackupDiff.compute(before: before, after: after)

        XCTAssertTrue(diff.hasChanges)
        XCTAssertEqual(diff.groupDiffs.count, 1)
        XCTAssertEqual(diff.groupDiffs[0].status, .modified)
        XCTAssertEqual(diff.groupDiffs[0].groupName, "New Name")
    }

    func testAppAddedToGroupDetected() {
        let groupId = UUID()
        let existingApp = makeApp("com.app.a")
        let newApp = makeApp("com.app.b", name: "App B")
        let before = makeExport(groups: [makeGroup(id: groupId, name: "Group", apps: [existingApp])])
        let after = makeExport(groups: [makeGroup(id: groupId, name: "Group", apps: [existingApp, newApp])])

        let diff = BackupDiff.compute(before: before, after: after)

        XCTAssertTrue(diff.hasChanges)
        XCTAssertEqual(diff.groupDiffs[0].status, .modified)

        let appChanges = diff.groupDiffs[0].appChanges
        XCTAssertEqual(appChanges.count, 2)
        XCTAssertTrue(appChanges.contains(where: { $0.bundleIdentifier == "com.app.a" && $0.status == .unchanged }))
        XCTAssertTrue(appChanges.contains(where: { $0.bundleIdentifier == "com.app.b" && $0.status == .added }))
    }

    func testAppRemovedFromGroupDetected() {
        let groupId = UUID()
        let app1 = makeApp("com.app.a")
        let app2 = makeApp("com.app.b")
        let before = makeExport(groups: [makeGroup(id: groupId, name: "Group", apps: [app1, app2])])
        let after = makeExport(groups: [makeGroup(id: groupId, name: "Group", apps: [app1])])

        let diff = BackupDiff.compute(before: before, after: after)

        XCTAssertTrue(diff.hasChanges)
        XCTAssertEqual(diff.groupDiffs[0].status, .modified)

        let appChanges = diff.groupDiffs[0].appChanges
        XCTAssertTrue(appChanges.contains(where: { $0.bundleIdentifier == "com.app.a" && $0.status == .unchanged }))
        XCTAssertTrue(appChanges.contains(where: { $0.bundleIdentifier == "com.app.b" && $0.status == .removed }))
    }

    func testGroupEnabledToggleDetected() {
        let groupId = UUID()
        let before = makeExport(groups: [AppGroup(id: groupId, name: "Group", apps: [], isEnabled: true)])
        let after = makeExport(groups: [AppGroup(id: groupId, name: "Group", apps: [], isEnabled: false)])

        let diff = BackupDiff.compute(before: before, after: after)

        XCTAssertTrue(diff.hasChanges)
        XCTAssertEqual(diff.groupDiffs.count, 1)
        XCTAssertEqual(diff.groupDiffs[0].status, .modified)
        XCTAssertTrue(
            diff.groupDiffs[0].groupChanges.contains {
                $0.key == "Group Enabled" && $0.oldValue == "enabled" && $0.newValue == "disabled"
            }
        )
    }

    func testCyclingModeChangeDetected() {
        let groupId = UUID()
        let before = makeExport(groups: [AppGroup(id: groupId, name: "Group", apps: [], openAppIfNeeded: false)])
        let after = makeExport(groups: [AppGroup(id: groupId, name: "Group", apps: [], openAppIfNeeded: true)])

        let diff = BackupDiff.compute(before: before, after: after)

        XCTAssertTrue(diff.hasChanges)
        XCTAssertEqual(diff.groupDiffs.count, 1)
        XCTAssertEqual(diff.groupDiffs[0].status, .modified)
        XCTAssertTrue(diff.groupDiffs[0].groupChanges.contains { $0.key == "Cycling Mode" })
    }

    func testPreviewResolvesShortcutUUIDCaseAndShowsActualAssignmentChanges() throws {
        let id = try XCTUnwrap(UUID(uuidString: "DDDDDDDD-1111-4222-8333-444444444444"))
        let group = makeGroup(id: id, name: "Group")
        let a = makeShortcut(KeyboardShortcuts.Key.a.rawValue, 256)
        let b = makeShortcut(KeyboardShortcuts.Key.b.rawValue, 256)
        let before = makeExport(groups: [group], shortcuts: [id.uuidString: a])
        let same = makeExport(groups: [group], shortcuts: [id.uuidString.lowercased(): a, id.uuidString: a])
        XCTAssertFalse(BackupDiff.compute(before: before, after: same).hasChanges)
        let after = makeExport(groups: [group], shortcuts: [id.uuidString.lowercased(): b])
        let diff = BackupDiff.compute(before: before, after: after)
        XCTAssertTrue(diff.hasChanges)
        let change = try XCTUnwrap(diff.groupDiffs.first?.groupChanges.first)
        XCTAssertEqual(change.key, "Keyboard Shortcut")
        XCTAssertEqual(change.oldValue, "⌘ + A")
        XCTAssertEqual(change.newValue, "⌘ + B")
    }

    func testDiffOfUnvalidatedSnapshotsNeverPicksAnAmbiguousShortcut() throws {
        let id = try XCTUnwrap(UUID(uuidString: "DDDDDDDD-1111-4222-8333-444444444444"))
        let group = makeGroup(id: id, name: "Group")
        let ambiguous = makeExport(groups: [group], shortcuts: [
            id.uuidString: makeShortcut(KeyboardShortcuts.Key.f18.rawValue, 0),
            id.uuidString.lowercased(): makeShortcut(KeyboardShortcuts.Key.f19.rawValue, 0)
        ])
        let unassigned = makeExport(groups: [group])

        // Direct model callers can compare snapshots before file validation.
        XCTAssertFalse(BackupDiff.compute(before: ambiguous, after: unassigned).hasChanges)
        XCTAssertFalse(BackupDiff.compute(before: unassigned, after: ambiguous).hasChanges)
    }

    func testPureGroupReorderShowsNewOrderAndOneBasedPositions() {
        let a = makeGroup(name: "A"), b = makeGroup(name: "B"), c = makeGroup(name: "C")
        let diff = BackupDiff.compute(before: makeExport(groups: [a, b, c]), after: makeExport(groups: [b, a, c]))
        XCTAssertTrue(diff.hasChanges)
        XCTAssertTrue(diff.settingChanges.isEmpty)
        XCTAssertEqual(diff.groupDiffs.map(\.id), [b.id, a.id, c.id])
        XCTAssertEqual(diff.groupDiffs.map(\.status), [.modified, .modified, .unchanged])
        let changes = diff.groupDiffs.flatMap(\.groupChanges)
        XCTAssertEqual(changes.map(\.key), ["Group Position", "Group Position"])
        XCTAssertEqual(changes.map(\.oldValue), ["2", "1"])
        XCTAssertEqual(changes.map(\.newValue), ["1", "2"])
    }

    func testLargeReversalDoesNotMarkTheUnmovedMiddleGroup() {
        let groups = (1...257).map { makeGroup(name: "Group \($0)") }
        let diff = BackupDiff.compute(
            before: makeExport(groups: groups),
            after: makeExport(groups: groups.reversed())
        )

        XCTAssertEqual(diff.groupDiffs.filter { $0.status == .modified }.count, 256)
        XCTAssertEqual(diff.groupDiffs[128].id, groups[128].id)
        XCTAssertEqual(diff.groupDiffs[128].status, .unchanged)
        XCTAssertTrue(diff.groupDiffs[128].groupChanges.isEmpty)
    }

    func testGroupInsertionAndDeletionPreserveSurvivingGroupPositionsInPreview() {
        let a = makeGroup(name: "A"), b = makeGroup(name: "B"), c = makeGroup(name: "C")
        let original = makeExport(groups: [a, b])
        let inserted = makeExport(groups: [c, a, b])
        let addition = BackupDiff.compute(before: original, after: inserted)
        let deletion = BackupDiff.compute(before: inserted, after: original)
        XCTAssertEqual(addition.groupDiffs.map(\.id), [c.id, a.id, b.id])
        XCTAssertEqual(addition.groupDiffs.map(\.status), [.added, .unchanged, .unchanged])
        XCTAssertEqual(deletion.groupDiffs.map(\.id), [a.id, b.id, c.id])
        XCTAssertEqual(deletion.groupDiffs.map(\.status), [.unchanged, .unchanged, .removed])
        XCTAssertTrue(addition.groupDiffs.flatMap(\.groupChanges).isEmpty)
        XCTAssertTrue(deletion.groupDiffs.flatMap(\.groupChanges).isEmpty)
    }

    func testGroupShortcutChangeDetected() {
        let groupId = UUID()
        let group = makeGroup(id: groupId, name: "Group")
        let before = makeExport(
            groups: [group],
            shortcuts: [groupId.uuidString: makeShortcut(0, 256)]
        )
        let after = makeExport(
            groups: [group],
            shortcuts: [groupId.uuidString: makeShortcut(6, 256)]
        )

        let diff = BackupDiff.compute(before: before, after: after)

        XCTAssertTrue(diff.hasChanges)
        XCTAssertEqual(diff.groupDiffs.count, 1)
        XCTAssertEqual(diff.groupDiffs[0].status, .modified)
        XCTAssertTrue(diff.groupDiffs[0].groupChanges.contains { $0.key == "Keyboard Shortcut" })
    }

    func testGroupShortcutChangeUsesModifierAndKeyCodeFallbackForUnmappedKey() {
        let groupId = UUID()
        let group = makeGroup(id: groupId, name: "Group")
        let unmappedKeyCode = KeyboardShortcuts.Key.leftBracket.rawValue
        let before = makeExport(groups: [group], shortcuts: nil)
        let after = makeExport(
            groups: [group],
            shortcuts: [groupId.uuidString: makeShortcut(unmappedKeyCode, 256)]
        )

        let diff = BackupDiff.compute(before: before, after: after)

        XCTAssertTrue(diff.hasChanges)
        guard let shortcutChange = diff.groupDiffs[0].groupChanges.first(where: { $0.key == "Keyboard Shortcut" }) else {
            return XCTFail("Expected keyboard shortcut change")
        }
        XCTAssertEqual(shortcutChange.oldValue, "none")
        XCTAssertEqual(shortcutChange.newValue, "⌘ + keyCode:\(unmappedKeyCode)")
    }

    func testGroupShortcutChangeUsesKeyCodeFallbackWithoutModifiersForUnmappedKey() {
        let groupId = UUID()
        let group = makeGroup(id: groupId, name: "Group")
        let unmappedKeyCode = KeyboardShortcuts.Key.rightBracket.rawValue
        let before = makeExport(groups: [group], shortcuts: nil)
        let after = makeExport(
            groups: [group],
            shortcuts: [groupId.uuidString: makeShortcut(unmappedKeyCode, 0)]
        )

        let diff = BackupDiff.compute(before: before, after: after)

        XCTAssertTrue(diff.hasChanges)
        guard let shortcutChange = diff.groupDiffs[0].groupChanges.first(where: { $0.key == "Keyboard Shortcut" }) else {
            return XCTFail("Expected keyboard shortcut change")
        }
        XCTAssertEqual(shortcutChange.newValue, "keyCode:\(unmappedKeyCode)")
    }

    func testUnchangedGroupAppsAllUnchanged() {
        let groupId = UUID()
        let apps = [makeApp("com.app.a"), makeApp("com.app.b")]
        let before = makeExport(groups: [makeGroup(id: groupId, name: "Group", apps: apps)])
        let after = makeExport(groups: [makeGroup(id: groupId, name: "Group", apps: apps)])

        let diff = BackupDiff.compute(before: before, after: after)

        XCTAssertFalse(diff.hasChanges)
        XCTAssertEqual(diff.groupDiffs[0].status, .unchanged)
        XCTAssertTrue(diff.groupDiffs[0].appChanges.allSatisfy { $0.status == .unchanged })
    }

    // MARK: - Multiple Group Changes

    func testMultipleGroupChanges() {
        let keepId = UUID()
        let removeId = UUID()
        let addId = UUID()

        let keepApp = makeApp("com.keep.app")
        let removeApp = makeApp("com.remove.app")
        let addApp = makeApp("com.add.app")

        let before = makeExport(groups: [
            makeGroup(id: keepId, name: "Keep", apps: [keepApp]),
            makeGroup(id: removeId, name: "Remove", apps: [removeApp])
        ])
        let after = makeExport(groups: [
            makeGroup(id: keepId, name: "Keep", apps: [keepApp]),
            makeGroup(id: addId, name: "Added", apps: [addApp])
        ])

        let diff = BackupDiff.compute(before: before, after: after)

        XCTAssertTrue(diff.hasChanges)
        XCTAssertEqual(diff.groupDiffs.count, 3)

        let unchanged = diff.groupDiffs.first(where: { $0.id == keepId })
        let removed = diff.groupDiffs.first(where: { $0.id == removeId })
        let added = diff.groupDiffs.first(where: { $0.id == addId })

        XCTAssertEqual(unchanged?.status, .unchanged)
        XCTAssertEqual(removed?.status, .removed)
        XCTAssertEqual(added?.status, .added)
    }

    // MARK: - Settings Changes

    func testShowHUDSettingChange() {
        let before = makeExport(groups: [], settings: AppSettings(showHUD: true, showShortcutInHUD: true))
        let after = makeExport(groups: [], settings: AppSettings(showHUD: false, showShortcutInHUD: true))

        let diff = BackupDiff.compute(before: before, after: after)

        XCTAssertTrue(diff.hasChanges)
        XCTAssertEqual(diff.settingChanges.count, 1)
        XCTAssertEqual(diff.settingChanges[0].key, "Show HUD")
        XCTAssertEqual(diff.settingChanges[0].oldValue, "true")
        XCTAssertEqual(diff.settingChanges[0].newValue, "false")
    }

    func testShowShortcutInHUDSettingChange() {
        let before = makeExport(groups: [], settings: AppSettings(showHUD: true, showShortcutInHUD: true))
        let after = makeExport(groups: [], settings: AppSettings(showHUD: true, showShortcutInHUD: false))

        let diff = BackupDiff.compute(before: before, after: after)

        XCTAssertTrue(diff.hasChanges)
        XCTAssertEqual(diff.settingChanges.count, 1)
        XCTAssertEqual(diff.settingChanges[0].key, "Show Shortcut in HUD")
    }

    func testLanguageSettingChange() {
        let before = makeExport(groups: [], settings: AppSettings(showHUD: true, showShortcutInHUD: true, selectedLanguage: "en"))
        let after = makeExport(groups: [], settings: AppSettings(showHUD: true, showShortcutInHUD: true, selectedLanguage: "ja"))

        let diff = BackupDiff.compute(before: before, after: after)

        XCTAssertTrue(diff.hasChanges)
        XCTAssertEqual(diff.settingChanges.count, 1)
        XCTAssertEqual(diff.settingChanges[0].key, "Language")
        XCTAssertEqual(diff.settingChanges[0].oldValue, "en")
        XCTAssertEqual(diff.settingChanges[0].newValue, "ja")
    }

    func testThemeSettingChange() {
        let before = makeExport(groups: [], settings: AppSettings(showHUD: true, showShortcutInHUD: true, appTheme: "light"))
        let after = makeExport(groups: [], settings: AppSettings(showHUD: true, showShortcutInHUD: true, appTheme: "dark"))

        let diff = BackupDiff.compute(before: before, after: after)

        XCTAssertTrue(diff.hasChanges)
        XCTAssertEqual(diff.settingChanges.count, 1)
        XCTAssertEqual(diff.settingChanges[0].key, "Theme")
        XCTAssertEqual(diff.settingChanges[0].oldValue, "light")
        XCTAssertEqual(diff.settingChanges[0].newValue, "dark")
    }

    func testMultipleSettingsChanged() {
        let before = makeExport(groups: [], settings: AppSettings(showHUD: true, showShortcutInHUD: true, selectedLanguage: "en", appTheme: "light"))
        let after = makeExport(groups: [], settings: AppSettings(showHUD: false, showShortcutInHUD: false, selectedLanguage: "ja", appTheme: "dark"))

        let diff = BackupDiff.compute(before: before, after: after)

        XCTAssertTrue(diff.hasChanges)
        XCTAssertEqual(diff.settingChanges.count, 4)
    }

    func testNoSettingsChange() {
        let settings = AppSettings(showHUD: true, showShortcutInHUD: false, selectedLanguage: "en", appTheme: "dark")
        let before = makeExport(groups: [], settings: settings)
        let after = makeExport(groups: [], settings: settings)

        let diff = BackupDiff.compute(before: before, after: after)

        XCTAssertTrue(diff.settingChanges.isEmpty)
    }

    // MARK: - Nil Settings Handling

    func testNilBeforeSettingsUsesDefaults() {
        let before = makeExport(groups: [], settings: nil)
        let after = makeExport(groups: [], settings: AppSettings(showHUD: false, showShortcutInHUD: true))

        let diff = BackupDiff.compute(before: before, after: after)

        XCTAssertTrue(diff.hasChanges)
        XCTAssertEqual(diff.settingChanges.count, 1)
        XCTAssertEqual(diff.settingChanges[0].key, "Show HUD")
    }

    func testNilAfterSettingsUsesDefaults() {
        let before = makeExport(groups: [], settings: AppSettings(showHUD: false, showShortcutInHUD: true))
        let after = makeExport(groups: [], settings: nil)

        let diff = BackupDiff.compute(before: before, after: after)

        XCTAssertTrue(diff.hasChanges)
        XCTAssertEqual(diff.settingChanges.count, 1)
        XCTAssertEqual(diff.settingChanges[0].key, "Show HUD")
    }

    func testBothNilSettingsNoChanges() {
        let before = makeExport(groups: [], settings: nil)
        let after = makeExport(groups: [], settings: nil)

        let diff = BackupDiff.compute(before: before, after: after)

        XCTAssertTrue(diff.settingChanges.isEmpty)
    }

    func testNilLanguageTreatedAsSystem() {
        let before = makeExport(groups: [], settings: AppSettings(showHUD: true, showShortcutInHUD: true, selectedLanguage: nil))
        let after = makeExport(groups: [], settings: AppSettings(showHUD: true, showShortcutInHUD: true, selectedLanguage: "system"))

        let diff = BackupDiff.compute(before: before, after: after)

        // nil and "system" should be treated the same
        XCTAssertTrue(diff.settingChanges.isEmpty)
    }

    func testNilThemeTreatedAsSystem() {
        let before = makeExport(groups: [], settings: AppSettings(showHUD: true, showShortcutInHUD: true, appTheme: nil))
        let after = makeExport(groups: [], settings: AppSettings(showHUD: true, showShortcutInHUD: true, appTheme: "system"))

        let diff = BackupDiff.compute(before: before, after: after)

        // nil and "system" should be treated the same
        XCTAssertTrue(diff.settingChanges.isEmpty)
    }

    // MARK: - Combined Group and Settings Changes

    func testGroupAndSettingsChangesBothDetected() {
        let groupId = UUID()
        let before = makeExport(
            groups: [makeGroup(id: groupId, name: "Old", apps: [])],
            settings: AppSettings(showHUD: true, showShortcutInHUD: true)
        )
        let after = makeExport(
            groups: [makeGroup(id: groupId, name: "New", apps: [])],
            settings: AppSettings(showHUD: false, showShortcutInHUD: true)
        )

        let diff = BackupDiff.compute(before: before, after: after)

        XCTAssertTrue(diff.hasChanges)
        XCTAssertEqual(diff.groupDiffs[0].status, .modified)
        XCTAssertEqual(diff.settingChanges.count, 1)
    }

    // MARK: - hasChanges Property

    func testHasChangesIsFalseWhenAllUnchanged() {
        let groupId = UUID()
        let groups = [makeGroup(id: groupId, name: "G", apps: [])]
        let settings = AppSettings(showHUD: true, showShortcutInHUD: true)

        let diff = BackupDiff.compute(
            before: makeExport(groups: groups, settings: settings),
            after: makeExport(groups: groups, settings: settings)
        )

        XCTAssertFalse(diff.hasChanges)
    }

    func testHasChangesIsTrueForGroupChangeOnly() {
        let before = makeExport(groups: [])
        let after = makeExport(groups: [makeGroup(name: "New")])

        let diff = BackupDiff.compute(before: before, after: after)

        XCTAssertTrue(diff.hasChanges)
    }

    func testHasChangesIsTrueForSettingChangeOnly() {
        let before = makeExport(groups: [], settings: AppSettings(showHUD: true, showShortcutInHUD: true))
        let after = makeExport(groups: [], settings: AppSettings(showHUD: false, showShortcutInHUD: true))

        let diff = BackupDiff.compute(before: before, after: after)

        XCTAssertTrue(diff.hasChanges)
    }

    // MARK: - Edge Cases

    func testGroupWithEmptyAppList() {
        let groupId = UUID()
        let before = makeExport(groups: [makeGroup(id: groupId, name: "Empty", apps: [])])
        let after = makeExport(groups: [makeGroup(id: groupId, name: "Empty", apps: [])])

        let diff = BackupDiff.compute(before: before, after: after)

        XCTAssertFalse(diff.hasChanges)
        XCTAssertEqual(diff.groupDiffs[0].appChanges.count, 0)
    }

    func testAllAppsReplacedInGroup() {
        let groupId = UUID()
        let before = makeExport(groups: [makeGroup(id: groupId, name: "G", apps: [makeApp("com.old.a"), makeApp("com.old.b")])])
        let after = makeExport(groups: [makeGroup(id: groupId, name: "G", apps: [makeApp("com.new.x"), makeApp("com.new.y")])])

        let diff = BackupDiff.compute(before: before, after: after)

        XCTAssertTrue(diff.hasChanges)
        let changes = diff.groupDiffs[0].appChanges
        let added = changes.filter { $0.status == .added }
        let removed = changes.filter { $0.status == .removed }
        XCTAssertEqual(added.count, 2)
        XCTAssertEqual(removed.count, 2)
    }

    func testAppOrderChangeDetected() {
        let groupId = UUID()
        let appA = makeApp("com.app.a", name: "App A")
        let appB = makeApp("com.app.b", name: "App B")
        let before = makeExport(groups: [makeGroup(id: groupId, name: "G", apps: [appA, appB])])
        let after = makeExport(groups: [makeGroup(id: groupId, name: "G", apps: [appB, appA])])

        let diff = BackupDiff.compute(before: before, after: after)

        XCTAssertTrue(diff.hasChanges)
        let changes = diff.groupDiffs[0].appChanges
        XCTAssertEqual(changes.filter { $0.status == .modified }.count, 2)
    }

    func testAppRenameWithSameBundleIDDetected() {
        let groupId = UUID()
        let before = makeExport(groups: [makeGroup(id: groupId, name: "G", apps: [makeApp("com.app.a", name: "Old Name")])])
        let after = makeExport(groups: [makeGroup(id: groupId, name: "G", apps: [makeApp("com.app.a", name: "New Name")])])

        let diff = BackupDiff.compute(before: before, after: after)

        XCTAssertTrue(diff.hasChanges)
        guard let rename = diff.groupDiffs[0].appChanges.first(where: { $0.status == .modified }) else {
            return XCTFail("Expected a modified app change for rename")
        }
        XCTAssertEqual(rename.oldAppName, "Old Name")
        XCTAssertEqual(rename.appName, "New Name")
    }

    func testInvalidShortcutKeysIgnored() {
        let group = makeGroup(name: "G")
        let before = makeExport(groups: [group], shortcuts: ["not-a-uuid": makeShortcut(0, 256)])
        let after = makeExport(groups: [group], shortcuts: nil)

        let diff = BackupDiff.compute(before: before, after: after)

        XCTAssertFalse(diff.hasChanges)
    }

    // MARK: - AppChange and GroupDiff Properties

    func testAppChangePropertiesArePopulated() {
        let groupId = UUID()
        let before = makeExport(groups: [makeGroup(id: groupId, name: "G", apps: [makeApp("com.old", name: "Old App")])])
        let after = makeExport(groups: [makeGroup(id: groupId, name: "G", apps: [makeApp("com.new", name: "New App")])])

        let diff = BackupDiff.compute(before: before, after: after)

        let added = diff.groupDiffs[0].appChanges.first(where: { $0.status == .added })
        XCTAssertEqual(added?.appName, "New App")
        XCTAssertEqual(added?.bundleIdentifier, "com.new")
        XCTAssertNotNil(added?.id)

        let removed = diff.groupDiffs[0].appChanges.first(where: { $0.status == .removed })
        XCTAssertEqual(removed?.appName, "Old App")
        XCTAssertEqual(removed?.bundleIdentifier, "com.old")
    }

    func testGroupDiffPropertiesArePopulated() {
        let groupId = UUID()
        let before = makeExport(groups: [makeGroup(id: groupId, name: "Group Name", apps: [])])
        let after = makeExport(groups: [makeGroup(id: groupId, name: "Group Name", apps: [])])

        let diff = BackupDiff.compute(before: before, after: after)

        XCTAssertEqual(diff.groupDiffs[0].id, groupId)
        XCTAssertEqual(diff.groupDiffs[0].groupName, "Group Name")
        XCTAssertEqual(diff.groupDiffs[0].status, .unchanged)
        XCTAssertEqual(diff.groupDiffs[0].appChanges.count, 0)
    }

    func testSettingChangePropertiesArePopulated() {
        let before = makeExport(groups: [], settings: AppSettings(showHUD: true, showShortcutInHUD: true))
        let after = makeExport(groups: [], settings: AppSettings(showHUD: false, showShortcutInHUD: true))

        let diff = BackupDiff.compute(before: before, after: after)

        let change = diff.settingChanges[0]
        XCTAssertNotNil(change.id)
        XCTAssertEqual(change.key, "Show HUD")
        XCTAssertEqual(change.oldValue, "true")
        XCTAssertEqual(change.newValue, "false")
    }

    func testAddedGroupWithEmptyApps() {
        let before = makeExport(groups: [])
        let after = makeExport(groups: [makeGroup(name: "Empty New")])

        let diff = BackupDiff.compute(before: before, after: after)

        XCTAssertEqual(diff.groupDiffs[0].status, .added)
        XCTAssertEqual(diff.groupDiffs[0].appChanges.count, 0)
    }

    func testRemovedGroupWithEmptyApps() {
        let before = makeExport(groups: [makeGroup(name: "Empty Old")])
        let after = makeExport(groups: [])

        let diff = BackupDiff.compute(before: before, after: after)

        XCTAssertEqual(diff.groupDiffs[0].status, .removed)
        XCTAssertEqual(diff.groupDiffs[0].appChanges.count, 0)
    }

    // MARK: - hasChanges with unchanged groups but no settings

    func testHasChangesNoSettingsNoGroupChanges() {
        let groupId = UUID()
        let diff = BackupDiff.compute(
            before: makeExport(groups: [makeGroup(id: groupId, name: "G")]),
            after: makeExport(groups: [makeGroup(id: groupId, name: "G")])
        )

        XCTAssertFalse(diff.hasChanges)
        XCTAssertTrue(diff.settingChanges.isEmpty)
    }

    // MARK: - Nil-coalescing paths for Language and Theme

    func testLanguageChangeFromNilToValue() {
        let before = makeExport(groups: [], settings: AppSettings(showHUD: true, showShortcutInHUD: true, selectedLanguage: nil))
        let after = makeExport(groups: [], settings: AppSettings(showHUD: true, showShortcutInHUD: true, selectedLanguage: "en"))

        let diff = BackupDiff.compute(before: before, after: after)

        XCTAssertTrue(diff.hasChanges)
        XCTAssertEqual(diff.settingChanges.count, 1)
        XCTAssertEqual(diff.settingChanges[0].key, "Language")
        XCTAssertEqual(diff.settingChanges[0].oldValue, "system")
        XCTAssertEqual(diff.settingChanges[0].newValue, "en")
    }

    func testThemeChangeFromNilToValue() {
        let before = makeExport(groups: [], settings: AppSettings(showHUD: true, showShortcutInHUD: true, appTheme: nil))
        let after = makeExport(groups: [], settings: AppSettings(showHUD: true, showShortcutInHUD: true, appTheme: "dark"))

        let diff = BackupDiff.compute(before: before, after: after)

        XCTAssertTrue(diff.hasChanges)
        XCTAssertEqual(diff.settingChanges.count, 1)
        XCTAssertEqual(diff.settingChanges[0].key, "Theme")
        XCTAssertEqual(diff.settingChanges[0].oldValue, "system")
        XCTAssertEqual(diff.settingChanges[0].newValue, "dark")
    }

    func testLanguageChangeFromValueToNil() {
        let before = makeExport(groups: [], settings: AppSettings(showHUD: true, showShortcutInHUD: true, selectedLanguage: "ja"))
        let after = makeExport(groups: [], settings: AppSettings(showHUD: true, showShortcutInHUD: true, selectedLanguage: nil))

        let diff = BackupDiff.compute(before: before, after: after)

        XCTAssertTrue(diff.hasChanges)
        XCTAssertEqual(diff.settingChanges.count, 1)
        XCTAssertEqual(diff.settingChanges[0].key, "Language")
        XCTAssertEqual(diff.settingChanges[0].oldValue, "ja")
        XCTAssertEqual(diff.settingChanges[0].newValue, "system")
    }

    func testThemeChangeFromValueToNil() {
        let before = makeExport(groups: [], settings: AppSettings(showHUD: true, showShortcutInHUD: true, appTheme: "light"))
        let after = makeExport(groups: [], settings: AppSettings(showHUD: true, showShortcutInHUD: true, appTheme: nil))

        let diff = BackupDiff.compute(before: before, after: after)

        XCTAssertTrue(diff.hasChanges)
        XCTAssertEqual(diff.settingChanges.count, 1)
        XCTAssertEqual(diff.settingChanges[0].key, "Theme")
        XCTAssertEqual(diff.settingChanges[0].oldValue, "light")
        XCTAssertEqual(diff.settingChanges[0].newValue, "system")
    }
}
