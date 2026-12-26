import Combine
import XCTest
import KeyboardShortcuts
#if canImport(ShortcutCycleCore)
@testable import ShortcutCycleCore
#endif
@testable import ShortcutCycle

private final class FailingCreateDirectoryFileManager: FileManager {
    private let mockedAppSupportURL: URL
    private(set) var createDirectoryCallCount = 0

    init(mockedAppSupportURL: URL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)) {
        self.mockedAppSupportURL = mockedAppSupportURL
        super.init()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func urls(for directory: SearchPathDirectory, in domainMask: SearchPathDomainMask) -> [URL] {
        [mockedAppSupportURL]
    }

    override func fileExists(atPath path: String) -> Bool {
        false
    }

    override func createDirectory(
        at url: URL,
        withIntermediateDirectories createIntermediates: Bool,
        attributes: [FileAttributeKey: Any]? = nil
    ) throws {
        createDirectoryCallCount += 1
        struct ForcedCreateDirectoryError: Error {}
        throw ForcedCreateDirectoryError()
    }
}

final class IsolatedAppSupportFileManager: FileManager {
    let appSupportURL: URL

    init(appSupportURL: URL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)) {
        self.appSupportURL = appSupportURL
        super.init()
        try? FileManager.default.createDirectory(at: appSupportURL, withIntermediateDirectories: true)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func urls(for directory: SearchPathDirectory, in domainMask: SearchPathDomainMask) -> [URL] {
        if directory == .applicationSupportDirectory {
            return [appSupportURL]
        }
        return super.urls(for: directory, in: domainMask)
    }
}

@MainActor
final class GroupStoreTests: IsolatedShortcutDefaultsTestCase {

    var userDefaults: UserDefaults!
    var store: GroupStore!

    override func setUp() {
        super.setUp()
        // Use a clean suite specifically for tests
        userDefaults = UserDefaults(suiteName: "TestDefaults")
        userDefaults.removePersistentDomain(forName: "TestDefaults")
        store = GroupStore(userDefaults: userDefaults)
    }

    override func tearDown() {
        // Clean up backup directory
        let fm = FileManager.default
        try? fm.removeItem(at: store.backupDirectory)
        userDefaults.removePersistentDomain(forName: "TestDefaults")
        store = nil
        userDefaults = nil
        super.tearDown()
    }

    // MARK: - Initial State

    func testInitialState() {
        // Defaults should be created
        XCTAssertEqual(store.groups.count, 2)
        XCTAssertEqual(store.groups.first?.name, "Browsers")
    }

    func testInitialSelectedGroupIsFirst() {
        XCTAssertEqual(store.selectedGroupId, store.groups.first?.id)
    }

    // MARK: - Add Group

    func testAddGroup() {
        let count = store.groups.count
        let newGroup = store.addGroup(name: "New Group")

        XCTAssertEqual(store.groups.count, count + 1)
        XCTAssertEqual(newGroup.name, "New Group")
        XCTAssertEqual(store.selectedGroupId, newGroup.id)
    }

    func testAddGroupSelectsNewGroup() {
        let group1 = store.addGroup(name: "First")
        XCTAssertEqual(store.selectedGroupId, group1.id)
        let group2 = store.addGroup(name: "Second")
        XCTAssertEqual(store.selectedGroupId, group2.id)
    }

    // MARK: - Delete Group

    func testDeleteGroup() {
        let group = store.groups.first!
        KeyboardShortcuts.setShortcut(.init(.f20), for: group.shortcutName)
        store.deleteGroup(group)

        XCTAssertFalse(store.groups.contains(where: { $0.id == group.id }))
        XCTAssertNil(KeyboardShortcuts.getShortcut(for: group.shortcutName))
    }

    func testDeleteSelectedGroupSelectsFirst() {
        let group = store.addGroup(name: "To Delete")
        XCTAssertEqual(store.selectedGroupId, group.id)

        store.deleteGroup(group)

        // Should fall back to first group
        XCTAssertEqual(store.selectedGroupId, store.groups.first?.id)
    }

    func testDeleteNonSelectedGroupKeepsSelection() {
        let first = store.groups.first!
        let added = store.addGroup(name: "Added")
        // Selection is now on 'added'
        XCTAssertEqual(store.selectedGroupId, added.id)

        // Delete the first group (not selected)
        store.deleteGroup(first)

        // Selection should remain on 'added'
        XCTAssertEqual(store.selectedGroupId, added.id)
    }

    func testDeleteAllGroupsResultsInNilSelection() {
        while let group = store.groups.first {
            store.deleteGroup(group)
        }

        XCTAssertTrue(store.groups.isEmpty)
        XCTAssertNil(store.selectedGroupId)
    }

    // MARK: - Update Group

    func testUpdateGroup() {
        var group = store.groups.first!
        group.name = "Updated Name"

        store.updateGroup(group)

        XCTAssertEqual(store.groups.first?.name, "Updated Name")
    }

    func testUpdateGroupNoOpWhenUnchanged() {
        let group = store.groups.first!
        store.updateGroup(group)
        XCTAssertEqual(store.groups.first?.name, group.name)
    }

    func testUpdateNonexistentGroupIsNoOp() {
        let phantom = AppGroup(name: "Phantom")
        let countBefore = store.groups.count
        store.updateGroup(phantom)
        XCTAssertEqual(store.groups.count, countBefore)
    }

    // MARK: - Move Groups

    func testMoveGroupsReorders() {
        let _ = store.addGroup(name: "Third")
        // Groups: Browsers, Chat, Third
        let originalFirst = store.groups[0].name

        store.moveGroups(from: IndexSet(integer: 0), to: 3)
        // Groups: Chat, Third, Browsers

        XCTAssertEqual(store.groups.last?.name, originalFirst)
    }

    // MARK: - App Management

    func testAddAppToGroup() {
        let groupId = store.groups.first!.id
        let app = AppItem(bundleIdentifier: "com.test.app", name: "Test App")

        store.addApp(app, to: groupId)

        let group = store.groups.first(where: { $0.id == groupId })
        XCTAssertEqual(group?.apps.count, 1)
        XCTAssertEqual(group?.apps.first?.bundleIdentifier, "com.test.app")
    }

    func testAddDuplicateAppToGroup() {
        let groupId = store.groups.first!.id
        let app = AppItem(bundleIdentifier: "com.test.app", name: "Test App")

        store.addApp(app, to: groupId)
        store.addApp(app, to: groupId)

        let group = store.groups.first(where: { $0.id == groupId })
        XCTAssertEqual(group?.apps.count, 1)
    }

    func testAddAppToNonexistentGroup() {
        let app = AppItem(bundleIdentifier: "com.test.app", name: "Test App")
        let countBefore = store.groups.flatMap(\.apps).count

        store.addApp(app, to: UUID())

        let countAfter = store.groups.flatMap(\.apps).count
        XCTAssertEqual(countBefore, countAfter)
    }

    func testRemoveAppFromGroup() {
        let groupId = store.groups.first!.id
        let app = AppItem(bundleIdentifier: "com.test.app", name: "Test App")

        store.addApp(app, to: groupId)
        store.removeApp(app, from: groupId)

        let group = store.groups.first(where: { $0.id == groupId })
        XCTAssertTrue(group?.apps.isEmpty ?? false)
    }

    func testMoveAppInGroup() {
        let groupId = store.groups.first!.id
        let app1 = AppItem(bundleIdentifier: "com.test.1", name: "App 1")
        let app2 = AppItem(bundleIdentifier: "com.test.2", name: "App 2")
        let app3 = AppItem(bundleIdentifier: "com.test.3", name: "App 3")

        store.addApp(app1, to: groupId)
        store.addApp(app2, to: groupId)
        store.addApp(app3, to: groupId)

        // Move first to end
        store.moveApp(in: groupId, from: IndexSet(integer: 0), to: 3)

        let group = store.groups.first(where: { $0.id == groupId })!
        XCTAssertEqual(group.apps[0].bundleIdentifier, "com.test.2")
        XCTAssertEqual(group.apps[1].bundleIdentifier, "com.test.3")
        XCTAssertEqual(group.apps[2].bundleIdentifier, "com.test.1")
    }

    func testReplaceAppsUpdatesOrderAndLastModified() {
        let groupId = store.groups.first!.id
        let app1 = AppItem(bundleIdentifier: "com.test.alpha", name: "Alpha")
        let app2 = AppItem(bundleIdentifier: "com.test.beta", name: "Beta")

        store.addApp(app1, to: groupId)
        store.addApp(app2, to: groupId)

        let originalGroup = try! XCTUnwrap(store.groups.first(where: { $0.id == groupId }))
        let originalLastModified = originalGroup.lastModified

        Thread.sleep(forTimeInterval: 0.01)
        store.replaceApps(in: groupId, with: [app2, app1])

        let updatedGroup = try! XCTUnwrap(store.groups.first(where: { $0.id == groupId }))
        XCTAssertEqual(updatedGroup.apps, [app2, app1])
        XCTAssertGreaterThanOrEqual(updatedGroup.lastModified, originalLastModified)
    }

    func testReplaceAppsNoOpWhenAppsAreUnchanged() {
        let groupId = store.groups.first!.id
        let app = AppItem(bundleIdentifier: "com.test.same", name: "Same")

        store.addApp(app, to: groupId)

        let originalGroup = try! XCTUnwrap(store.groups.first(where: { $0.id == groupId }))
        let originalLastModified = originalGroup.lastModified

        store.replaceApps(in: groupId, with: originalGroup.apps)

        let updatedGroup = try! XCTUnwrap(store.groups.first(where: { $0.id == groupId }))
        XCTAssertEqual(updatedGroup.apps, originalGroup.apps)
        XCTAssertEqual(updatedGroup.lastModified, originalLastModified)
    }

    // MARK: - Last Active App

    func testUpdateLastActiveApp() {
        let groupId = store.groups.first!.id

        store.updateLastActiveApp(bundleId: "com.active.app", for: groupId)

        let group = store.groups.first(where: { $0.id == groupId })
        XCTAssertEqual(group?.lastActiveAppBundleId, "com.active.app")
    }

    func testUpdateLastActiveAppOverwritesPrevious() {
        let groupId = store.groups.first!.id

        store.updateLastActiveApp(bundleId: "com.first.app", for: groupId)
        store.updateLastActiveApp(bundleId: "com.second.app", for: groupId)

        let group = store.groups.first(where: { $0.id == groupId })
        XCTAssertEqual(group?.lastActiveAppBundleId, "com.second.app")
    }

    func testUpdateLastActiveAppNonexistentGroup() {
        // Should not crash
        store.updateLastActiveApp(bundleId: "com.test.app", for: UUID())
    }

    func testGroupShortcutPublishesFirstAssignmentReplacementAndRemoval() {
        let group = store.addGroup(name: "Writing")
        let first = KeyboardShortcuts.Shortcut(.one, modifiers: [.option])
        let second = KeyboardShortcuts.Shortcut(.two, modifiers: [.option])
        var changes = 0
        let observation = store.objectWillChange.sink { changes += 1 }
        defer { observation.cancel() }

        XCTAssertFalse(store.setGroupShortcut(first, for: UUID()))
        XCTAssertEqual(changes, 0)
        XCTAssertTrue(store.setGroupShortcut(first, for: group.id))
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(KeyboardShortcuts.getShortcut(for: group.shortcutName), first)
        XCTAssertFalse(store.setGroupShortcut(first, for: group.id))
        XCTAssertEqual(changes, 1)

        XCTAssertTrue(store.setGroupShortcut(second, for: group.id))
        XCTAssertEqual(changes, 2)
        XCTAssertTrue(store.setGroupShortcut(nil, for: group.id))
        XCTAssertEqual(changes, 3)
        XCTAssertNil(KeyboardShortcuts.getShortcut(for: group.shortcutName))
        XCTAssertEqual(store.selectedGroup?.recentShortcuts, [ShortcutData(second), ShortcutData(first)])
    }

    func testDisabledGroupKeepsNewShortcutWithoutRegisteringIt() {
        let group = store.addGroup(name: "Writing")
        let first = KeyboardShortcuts.Shortcut(.f18, modifiers: [.control, .option, .shift, .command])
        let next = KeyboardShortcuts.Shortcut(.f19, modifiers: [.control, .option, .shift, .command])
        KeyboardShortcuts.isEnabled = true
        defer { KeyboardShortcuts.setShortcut(nil, for: group.shortcutName) }

        XCTAssertTrue(store.setGroupShortcut(first, for: group.id))
        XCTAssertTrue(KeyboardShortcuts.isEnabled(for: group.shortcutName))
        store.toggleGroupEnabled(group)
        XCTAssertFalse(KeyboardShortcuts.isEnabled(for: group.shortcutName))

        XCTAssertTrue(store.setGroupShortcut(next, for: group.id))
        XCTAssertEqual(KeyboardShortcuts.getShortcut(for: group.shortcutName), next)
        XCTAssertFalse(KeyboardShortcuts.isEnabled(for: group.shortcutName))

        XCTAssertTrue(store.setGroupShortcut(nil, for: group.id))
        XCTAssertNil(KeyboardShortcuts.getShortcut(for: group.shortcutName))
        XCTAssertTrue(store.setGroupShortcut(first, for: group.id))
        XCTAssertFalse(KeyboardShortcuts.isEnabled(for: group.shortcutName))
    }

    func testRememberShortcutUpdatesAndPersistsGroupHistory() {
        let groupId = store.groups.first!.id
        let shortcut = KeyboardShortcuts.Shortcut(.one, modifiers: [.option])

        store.rememberShortcut(shortcut, for: groupId)

        XCTAssertEqual(
            store.groups.first(where: { $0.id == groupId })?.recentShortcuts,
            [ShortcutData(shortcut)]
        )

        let reloadedStore = GroupStore(userDefaults: userDefaults)
        XCTAssertEqual(
            reloadedStore.groups.first(where: { $0.id == groupId })?.recentShortcuts,
            [ShortcutData(shortcut)]
        )
    }

    func testRememberShortcutForMissingGroupIsNoOp() {
        let groupsBefore = store.groups

        store.rememberShortcut(
            KeyboardShortcuts.Shortcut(.one, modifiers: [.option]),
            for: UUID()
        )

        XCTAssertEqual(store.groups, groupsBefore)
    }

    func testUpdateLastActiveAppDoesNotScheduleAutoBackup() {
        let fm = FileManager.default
        let groupId = store.groups.first!.id

        let countBefore = ((try? fm.contentsOfDirectory(at: store.backupDirectory, includingPropertiesForKeys: nil))?.filter {
            $0.lastPathComponent.hasPrefix("backup ") && $0.pathExtension == "json"
        } ?? []).count

        store.updateLastActiveApp(bundleId: "com.runtime.app::1", for: groupId)
        store.flushPendingBackup()

        let countAfter = ((try? fm.contentsOfDirectory(at: store.backupDirectory, includingPropertiesForKeys: nil))?.filter {
            $0.lastPathComponent.hasPrefix("backup ") && $0.pathExtension == "json"
        } ?? []).count

        XCTAssertEqual(countAfter, countBefore)
    }

    // MARK: - Toggle Group Enabled

    func testToggleGroupEnabled() {
        let group = store.groups.first!
        XCTAssertTrue(group.isEnabled)

        store.toggleGroupEnabled(group)

        let updated = store.groups.first(where: { $0.id == group.id })
        XCTAssertFalse(updated?.isEnabled ?? true)
    }

    func testToggleGroupEnabledTwiceRestoresState() {
        let group = store.groups.first!

        store.toggleGroupEnabled(group)
        store.toggleGroupEnabled(store.groups.first(where: { $0.id == group.id })!)

        let updated = store.groups.first(where: { $0.id == group.id })
        XCTAssertTrue(updated?.isEnabled ?? false)
    }

    // MARK: - Rename Group

    func testRenameGroup() {
        let group = store.groups.first!
        let oldModified = group.lastModified

        store.renameGroup(group, newName: "Renamed")

        let updated = store.groups.first(where: { $0.id == group.id })
        XCTAssertEqual(updated?.name, "Renamed")
        XCTAssertGreaterThanOrEqual(updated?.lastModified ?? .distantPast, oldModified)
    }

    // MARK: - Selected Group Property

    func testSelectedGroupGetter() {
        let group = store.groups.first!
        store.selectedGroupId = group.id

        XCTAssertEqual(store.selectedGroup?.id, group.id)
    }

    func testSelectedGroupSetterUpdatesGroup() {
        var group = store.groups.first!
        store.selectedGroupId = group.id
        group.name = "Via Setter"

        store.selectedGroup = group

        XCTAssertEqual(store.groups.first?.name, "Via Setter")
    }

    // MARK: - Export/Import Round-Trip

    func testExportImportRoundTrip() throws {
        let _ = store.addGroup(name: "Export Test")
        let app = AppItem(bundleIdentifier: "com.export.app", name: "Export App")
        store.addApp(app, to: store.groups.last!.id)

        let data = try store.exportData()

        // Create a fresh store and import
        let freshDefaults = UserDefaults(suiteName: "TestImport")!
        freshDefaults.removePersistentDomain(forName: "TestImport")
        let freshStore = GroupStore(userDefaults: freshDefaults)

        _ = try freshStore.importData(data) { _, _ in nil }

        XCTAssertTrue(freshStore.groups.contains(where: { $0.name == "Export Test" }))
        let importedGroup = freshStore.groups.first(where: { $0.name == "Export Test" })
        XCTAssertEqual(importedGroup?.apps.first?.bundleIdentifier, "com.export.app")

        // Cleanup
        try? FileManager.default.removeItem(at: freshStore.backupDirectory)
        freshDefaults.removePersistentDomain(forName: "TestImport")
    }

    func testImportMalformedDataThrows() {
        let badData = "not json".data(using: .utf8)!
        XCTAssertThrowsError(try store.importData(badData) { _, _ in nil })
    }

    func testImportRejectsInvalidVersionWithoutMutatingState() throws {
        let existingGroups = store.groups
        let existingGroup = existingGroups[0]
        let existingShortcut = KeyboardShortcuts.Shortcut(.f20)
        KeyboardShortcuts.setShortcut(existingShortcut, for: existingGroup.shortcutName)
        defer { KeyboardShortcuts.setShortcut(nil, for: existingGroup.shortcutName) }

        let importedGroup = AppGroup(name: "Invalid Version")
        let payload = SettingsExport(
            groups: [importedGroup],
            shortcuts: [
                importedGroup.id.uuidString: ShortcutData(
                    KeyboardShortcuts.Shortcut(.one, modifiers: [.option])
                )
            ]
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let validData = try encoder.encode(payload)
        var json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: validData) as? [String: Any]
        )
        json["version"] = 0
        let invalidVersionData = try JSONSerialization.data(withJSONObject: json)

        XCTAssertThrowsError(
            try store.importData(invalidVersionData) { _, _ in nil }
        ) { error in
            guard case SettingsExportError.invalidVersion = error else {
                return XCTFail("Expected invalidVersion, got \(error)")
            }
        }

        XCTAssertEqual(store.groups, existingGroups)
        XCTAssertEqual(
            KeyboardShortcuts.getShortcut(for: existingGroup.shortcutName),
            existingShortcut
        )
        XCTAssertNil(KeyboardShortcuts.getShortcut(for: importedGroup.shortcutName))
    }

    func testImportRejectsUndefinedCarbonKeyCodeWithoutMutatingState() throws {
        let existingGroups = store.groups
        let existingGroup = existingGroups[0]
        let existingShortcut = KeyboardShortcuts.Shortcut(.f20)
        KeyboardShortcuts.setShortcut(existingShortcut, for: existingGroup.shortcutName)
        defer { KeyboardShortcuts.setShortcut(nil, for: existingGroup.shortcutName) }

        let importedGroup = AppGroup(name: "Undefined Key Code")
        let payload = SettingsExport(
            groups: [importedGroup],
            shortcuts: [
                importedGroup.id.uuidString: ShortcutData(
                    carbonKeyCode: 0x7F,
                    carbonModifiers: KeyboardShortcuts.Shortcut(
                        .a,
                        modifiers: [.command]
                    ).carbonModifiers
                )
            ]
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(payload)

        XCTAssertEqual(
            try store.importData(data) { _, _ in nil },
            .rejected(.invalidShortcut)
        )
        XCTAssertEqual(store.groups, existingGroups)
        XCTAssertEqual(
            KeyboardShortcuts.getShortcut(for: existingGroup.shortcutName),
            existingShortcut
        )
        XCTAssertNil(KeyboardShortcuts.getShortcut(for: importedGroup.shortcutName))
    }

    func testImportReplacesExistingGroups() throws {
        let newGroup = AppGroup(name: "Imported")
        let export = SettingsExport(groups: [newGroup])

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(export)

        _ = try store.importData(data) { _, _ in nil }

        XCTAssertEqual(store.groups.count, 1)
        XCTAssertEqual(store.groups.first?.name, "Imported")
    }

    // MARK: - Persistence

    func testGroupsPersistAcrossStoreInstances() {
        _ = store.addGroup(name: "Persistent")

        // Create new store with same defaults
        let store2 = GroupStore(userDefaults: userDefaults)
        XCTAssertTrue(store2.groups.contains(where: { $0.name == "Persistent" }))
    }

    func testDebouncedSavePersistsOnlyAfterFlushPendingSave() {
        let suiteName = "TestDebouncedSave-\(UUID().uuidString)"
        let isolatedDefaults = UserDefaults(suiteName: suiteName)!
        isolatedDefaults.removePersistentDomain(forName: suiteName)
        defer { isolatedDefaults.removePersistentDomain(forName: suiteName) }

        let isolatedFileManager = IsolatedAppSupportFileManager()
        defer { try? FileManager.default.removeItem(at: isolatedFileManager.appSupportURL) }

        let debouncedStore = GroupStore(
            userDefaults: isolatedDefaults,
            backupDebounceInterval: 0,
            saveDebounceInterval: 60,
            fileManager: isolatedFileManager
        )
        debouncedStore.flushPendingSave()

        _ = debouncedStore.addGroup(name: "Deferred Persist")

        let beforeFlushStore = GroupStore(
            userDefaults: isolatedDefaults,
            backupDebounceInterval: 0,
            saveDebounceInterval: 0,
            fileManager: isolatedFileManager
        )
        XCTAssertFalse(beforeFlushStore.groups.contains(where: { $0.name == "Deferred Persist" }))

        debouncedStore.flushPendingSave()

        let afterFlushStore = GroupStore(
            userDefaults: isolatedDefaults,
            backupDebounceInterval: 0,
            saveDebounceInterval: 0,
            fileManager: isolatedFileManager
        )
        XCTAssertTrue(afterFlushStore.groups.contains(where: { $0.name == "Deferred Persist" }))
    }

    func testDebouncedSaveTimerCallbackPersistsChanges() async throws {
        let suiteName = "TestDebouncedSaveTimer-\(UUID().uuidString)"
        let isolatedDefaults = UserDefaults(suiteName: suiteName)!
        isolatedDefaults.removePersistentDomain(forName: suiteName)
        defer { isolatedDefaults.removePersistentDomain(forName: suiteName) }

        let isolatedFileManager = IsolatedAppSupportFileManager()
        defer { try? FileManager.default.removeItem(at: isolatedFileManager.appSupportURL) }

        let debouncedStore = GroupStore(
            userDefaults: isolatedDefaults,
            backupDebounceInterval: 0,
            saveDebounceInterval: 0.05,
            fileManager: isolatedFileManager
        )
        debouncedStore.flushPendingSave()

        let saveKey = "ShortcutCycle.Groups"
        let groupsBeforeAdd = try XCTUnwrap(isolatedDefaults.data(forKey: saveKey))
        let newGroup = debouncedStore.addGroup(name: "Timer Persist")

        let beforeTimerStore = GroupStore(
            userDefaults: isolatedDefaults,
            backupDebounceInterval: 0,
            saveDebounceInterval: 0,
            fileManager: isolatedFileManager
        )
        XCTAssertFalse(beforeTimerStore.groups.contains(where: { $0.id == newGroup.id }))

        // The timer queues the save on the main actor, so suspend while waiting for it.
        let deadline = ContinuousClock.now + .seconds(2)
        while isolatedDefaults.data(forKey: saveKey) == groupsBeforeAdd,
              ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }

        let afterTimerStore = GroupStore(
            userDefaults: isolatedDefaults,
            backupDebounceInterval: 0,
            saveDebounceInterval: 0,
            fileManager: isolatedFileManager
        )
        withExtendedLifetime(debouncedStore) {
            XCTAssertTrue(afterTimerStore.groups.contains(where: { $0.id == newGroup.id }),
                          "The save timer should persist the new group")
        }
    }

    // MARK: - Manual Backup Tests

    func testManualBackupSavesFile() {
        _ = store.addGroup(name: "BackupTest")
        let result = store.manualBackup()
        XCTAssertEqual(result, .saved)

        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: store.backupDirectory, includingPropertiesForKeys: nil))?.filter {
            $0.lastPathComponent.hasPrefix("backup ") && $0.pathExtension == "json"
        } ?? []
        XCTAssertGreaterThanOrEqual(files.count, 1)
    }

    func testManualBackupNoChangeSkips() {
        _ = store.addGroup(name: "BackupTest2")
        let first = store.manualBackup()
        XCTAssertEqual(first, .saved)

        let second = store.manualBackup()
        XCTAssertEqual(second, .noChange)
    }

    func testManualBackupSkipsWhenOnlyRuntimeStateChanges() {
        _ = store.addGroup(name: "RuntimeOnly")
        let first = store.manualBackup()
        XCTAssertEqual(first, .saved)

        let groupId = store.groups.first!.id
        store.updateLastActiveApp(bundleId: "com.runtime.app::1", for: groupId)

        let second = store.manualBackup()
        XCTAssertEqual(second, .noChange)
    }

    func testPerformAutoBackupSkipsDuplicate() {
        _ = store.addGroup(name: "AutoBackupTest")
        store.flushPendingBackup()

        let fm = FileManager.default
        let countBefore = ((try? fm.contentsOfDirectory(at: store.backupDirectory, includingPropertiesForKeys: nil))?.filter {
            $0.lastPathComponent.hasPrefix("backup ") && $0.pathExtension == "json"
        } ?? []).count

        // Flush again without changes
        store.flushPendingBackup()

        let countAfter = ((try? fm.contentsOfDirectory(at: store.backupDirectory, includingPropertiesForKeys: nil))?.filter {
            $0.lastPathComponent.hasPrefix("backup ") && $0.pathExtension == "json"
        } ?? []).count

        XCTAssertEqual(countBefore, countAfter)
    }

    func testPerformAutoBackupSkipsDuplicateContent() {
        // This test exercises the contentEqual path inside performAutoBackup.
        // 1. Ensure a backup exists that matches current state via manual backup
        let result = store.manualBackup()
        XCTAssertTrue(result == .saved || result == .noChange)

        // 2. A no-op move triggers saveGroups/scheduleAutoBackup without changing content
        //    Since lastBackupTime was just set (by setUp's init), it schedules a timer.
        store.moveGroups(from: IndexSet(integer: 0), to: 0)

        let fm = FileManager.default
        let countBefore = ((try? fm.contentsOfDirectory(at: store.backupDirectory, includingPropertiesForKeys: nil))?.filter {
            $0.lastPathComponent.hasPrefix("backup ") && $0.pathExtension == "json"
        } ?? []).count

        // 3. Flush → performAutoBackup runs, content matches existing backup → no new file
        store.flushPendingBackup()

        let countAfter = ((try? fm.contentsOfDirectory(at: store.backupDirectory, includingPropertiesForKeys: nil))?.filter {
            $0.lastPathComponent.hasPrefix("backup ") && $0.pathExtension == "json"
        } ?? []).count

        XCTAssertEqual(countBefore, countAfter)
    }

    func testManualBackupAfterChangeCreatesNewFile() {
        _ = store.addGroup(name: "Initial")
        let first = store.manualBackup()
        XCTAssertEqual(first, .saved)

        // Make a change
        _ = store.addGroup(name: "Changed")

        let second = store.manualBackup()
        XCTAssertEqual(second, .saved)
    }

    func testPublicationSlotsPreserveEveryDistinctCheckpoint() throws {
        let files = IsolatedAppSupportFileManager()
        defer { try? FileManager.default.removeItem(at: files.appSupportURL) }
        let isolated = GroupStore(userDefaults: userDefaults, fileManager: files, autoBackupEnabled: false)
        let payloads = ["first", "second", "third"].map { Data($0.utf8) }
        for payload in payloads {
            try isolated.writeBackup(payload)
        }
        let urls = try FileManager.default.contentsOfDirectory(at: isolated.backupDirectory, includingPropertiesForKeys: nil)
        XCTAssertEqual(urls.count, payloads.count)
        XCTAssertTrue(urls.allSatisfy { $0.lastPathComponent.hasPrefix("backup ") && $0.pathExtension == "json" })
        XCTAssertEqual(Set(try urls.map { try Data(contentsOf: $0) }), Set(payloads))
    }

    func testManualBackupDedupesAgainstSameFileAsLatestURLRestoreWhenDatesTie() throws {
        let files = IsolatedAppSupportFileManager()
        defer { try? FileManager.default.removeItem(at: files.appSupportURL) }
        let isolated = GroupStore(userDefaults: userDefaults, fileManager: files, autoBackupEnabled: false)
        let directory = isolated.backupDirectory
        let first = directory.appendingPathComponent("backup a.json")
        let last = directory.appendingPathComponent("backup b.json")
        try isolated.exportData().write(to: last)
        try Data("older snapshot".utf8).write(to: first)
        let commonDate = Date(timeIntervalSinceReferenceDate: 123_456)
        for file in [first, last] {
            try files.setAttributes([.creationDate: commonDate], ofItemAtPath: file.path)
        }
        XCTAssertEqual(URLCommandFileValidation.creationDate(for: first), URLCommandFileValidation.creationDate(for: last))
        let latest = try URLCommandFileValidation.resolveBackupURL(
            target: nil, backupDirectory: directory, home: files.appSupportURL
        ).get()
        XCTAssertEqual(latest.lastPathComponent, last.lastPathComponent)
        XCTAssertEqual(isolated.manualBackup(), .noChange)
    }

    func testPublishedOrderDrivesBrowserRestoreDedupeAndRetentionAfterClockRollback() async throws {
        let files = IsolatedAppSupportFileManager()
        defer { try? FileManager.default.removeItem(at: files.appSupportURL) }
        let isolated = GroupStore(userDefaults: userDefaults, fileManager: files, autoBackupEnabled: false)
        let group = try XCTUnwrap(isolated.groups.first)
        let directory = isolated.backupDirectory
        let date = Date().addingTimeInterval(-10)
        let legacy = directory.appendingPathComponent("backup 2026-01-01 00-00-00.json")
        try isolated.exportData().write(to: legacy)
        try files.setAttributes([.creationDate: date.addingTimeInterval(600)], ofItemAtPath: legacy.path)
        var checkpoints: [URL] = []
        for name in ["First", "Second", "Third"] {
            isolated.renameGroup(group, newName: name)
            XCTAssertEqual(isolated.manualBackup(), .saved)
            let latest = try URLCommandFileValidation.resolveBackupURL(target: nil, backupDirectory: directory, home: files.appSupportURL).get()
            let timestamp = checkpoints.count == 2 ? date.addingTimeInterval(-60) : date
            try files.setAttributes([.creationDate: timestamp], ofItemAtPath: latest.path)
            checkpoints.append(latest)
            XCTAssertEqual(isolated.manualBackup(), .noChange)
        }

        let expected = Array(checkpoints.reversed()) + [legacy]
        let reader = BackupBrowserReader()
        let listed = await reader.list(in: directory)
        XCTAssertEqual(listed.map { $0.url.lastPathComponent }, expected.map(\.lastPathComponent))
        let pair = await reader.pair(selected: listed[0].url, comparing: listed[1].url)
        XCTAssertEqual(pair.0?.export.groups.first?.name, "Third")
        XCTAssertEqual(pair.1?.export.groups.first?.name, "Second")
        for (index, url) in expected.enumerated() {
            let restored = try URLCommandFileValidation.resolveBackupURL(target: .index(index + 1), backupDirectory: directory, home: files.appSupportURL).get()
            XCTAssertEqual(restored.lastPathComponent, url.lastPathComponent)
        }
        let restoredLegacy = try URLCommandFileValidation.resolveBackupURL(target: .name(legacy.lastPathComponent), backupDirectory: directory, home: files.appSupportURL).get()
        XCTAssertEqual(restoredLegacy.lastPathComponent, legacy.lastPathComponent)
        let history = expected.map { BackupRetention.TimedFile(url: $0, date: URLCommandFileValidation.creationDate(for: $0)) }
        XCTAssertEqual(Set(BackupRetention.filesToDelete(from: history, maxCount: 2)), Set([legacy, checkpoints[0]]))
    }

    func testDeletingNewestBackupNeverRedirectsItsSavedNameToAnotherSnapshot() throws {
        let files = IsolatedAppSupportFileManager()
        defer { try? FileManager.default.removeItem(at: files.appSupportURL) }
        let original = GroupStore(userDefaults: userDefaults, fileManager: files, autoBackupEnabled: false)
        let directory = original.backupDirectory
        let group = try XCTUnwrap(original.groups.first)
        func resolve(_ target: URLBackupTarget?) throws -> URL {
            try URLCommandFileValidation.resolveBackupURL(target: target, backupDirectory: directory, home: files.appSupportURL).get()
        }
        func snapshotName(_ url: URL) throws -> String? {
            try SettingsExport.validate(data: Data(contentsOf: url)).get().groups.first?.name
        }

        XCTAssertEqual(original.manualBackup(), .saved)
        original.renameGroup(group, newName: "Deleted checkpoint")
        XCTAssertEqual(original.manualBackup(), .saved)
        let deleted = try resolve(nil)
        let savedName = URLBackupTarget.name(deleted.lastPathComponent)
        XCTAssertEqual(try snapshotName(resolve(savedName)), "Deleted checkpoint")
        try files.removeItem(at: deleted)

        let reopened = GroupStore(userDefaults: userDefaults, fileManager: files, autoBackupEnabled: false)
        reopened.renameGroup(group, newName: "Replacement checkpoint")
        XCTAssertEqual(reopened.manualBackup(), .saved)
        let latest = try resolve(nil)
        XCTAssertNotEqual(latest.lastPathComponent, deleted.lastPathComponent)
        XCTAssertEqual(BackupRetention.TimedFile.publicationSequence(in: latest.lastPathComponent), 2)
        XCTAssertEqual(BackupRetention.TimedFile.publicationSequence(in: deleted.lastPathComponent), 2)
        XCTAssertFalse(files.fileExists(atPath: try resolve(savedName).path))
        XCTAssertThrowsError(try snapshotName(resolve(savedName)))
        XCTAssertEqual(try snapshotName(latest), "Replacement checkpoint")
        XCTAssertEqual(try snapshotName(resolve(.name(latest.lastPathComponent))), "Replacement checkpoint")
    }

    func testFailedAtomicPublicationRemovesOnlyTheStagingFile() throws {
        let files = IsolatedAppSupportFileManager()
        defer { try? FileManager.default.removeItem(at: files.appSupportURL) }
        let isolated = GroupStore(userDefaults: userDefaults, fileManager: files, autoBackupEnabled: false)
        let staged = isolated.backupDirectory.appendingPathComponent(".staged")
        try Data("checkpoint".utf8).write(to: staged)
        // Exhausting the finite filename sequence must leave the last published file intact.
        let lastName = "backup checkpoint-\(UInt64.max).json"
        let last = isolated.backupDirectory.appendingPathComponent(lastName)
        try Data("existing".utf8).write(to: last)
        XCTAssertThrowsError(try isolated.publishStagedBackup(staged))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: isolated.backupDirectory.path), [lastName])
        XCTAssertEqual(try Data(contentsOf: last), Data("existing".utf8))
        try FileManager.default.removeItem(at: last)
        // Missing stage fails the exclusive rename, a missing parent fails the lock.
        XCTAssertThrowsError(try isolated.publishStagedBackup(staged))
        XCTAssertThrowsError(try isolated.publishStagedBackup(staged.appendingPathComponent("missing")))
    }

    func testConfigurationChangesFlushLatestSettingsAndShortcutOnTermination() throws {
        let files = IsolatedAppSupportFileManager()
        defer { try? FileManager.default.removeItem(at: files.appSupportURL) }
        let isolated = GroupStore(userDefaults: userDefaults, fileManager: files)
        let group = try XCTUnwrap(isolated.groups.first)
        let preferences = UserDefaults.standard
        let initialHUD = preferences.object(forKey: "showHUD")
        defer {
            preferences.set(initialHUD, forKey: "showHUD")
            KeyboardShortcuts.setShortcut(nil, for: group.shortcutName)
        }
        preferences.set(true, forKey: "showHUD")
        isolated.configurationDidChange() // Establish the last automatic checkpoint.
        let initial = try FileManager.default.contentsOfDirectory(atPath: isolated.backupDirectory.path)
        XCTAssertEqual(initial.count, 1)
        let shortcut = KeyboardShortcuts.Shortcut(.f19)
        KeyboardShortcuts.setShortcut(shortcut, for: group.shortcutName)
        isolated.configurationDidChange()
        preferences.set(false, forKey: "showHUD")
        isolated.configurationDidChange()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: isolated.backupDirectory.path), initial)
        NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: nil)
        let final = try FileManager.default.contentsOfDirectory(atPath: isolated.backupDirectory.path)
        let added = Set(final).subtracting(initial)
        XCTAssertEqual(added.count, 1)
        let payload = try Data(contentsOf: isolated.backupDirectory.appendingPathComponent(XCTUnwrap(added.first)))
        let saved = try SettingsExport.validate(data: payload).get()
        XCTAssertEqual(saved.settings?.showHUD, false)
        XCTAssertEqual(saved.shortcuts?[group.id.uuidString], ShortcutData(shortcut))
    }

    func testManualBackupReturnsErrorWhenDirectoryCreationFails() {
        let suiteName = "TestManualBackupWriteFailure-\(UUID().uuidString)"
        let failingDefaults = UserDefaults(suiteName: suiteName)!
        failingDefaults.removePersistentDomain(forName: suiteName)
        defer { failingDefaults.removePersistentDomain(forName: suiteName) }

        let failingFileManager = FailingCreateDirectoryFileManager()
        let failingStore = GroupStore(userDefaults: failingDefaults, fileManager: failingFileManager)

        let result = failingStore.manualBackup()
        if case .error(let message) = result {
            XCTAssertTrue(message.hasPrefix("Write failed:"))
        } else {
            XCTFail("Expected manualBackup to return .error when backup directory cannot be created")
        }

        XCTAssertGreaterThan(
            failingFileManager.createDirectoryCallCount,
            0,
            "Expected backupDirectory creation attempts to occur"
        )
    }

    func testAutoBackupWriteFailureIsHandledWhenDirectoryCreationFails() {
        let suiteName = "TestAutoBackupWriteFailure-\(UUID().uuidString)"
        let failingDefaults = UserDefaults(suiteName: suiteName)!
        failingDefaults.removePersistentDomain(forName: suiteName)
        defer { failingDefaults.removePersistentDomain(forName: suiteName) }

        let failingFileManager = FailingCreateDirectoryFileManager()
        let failingStore = GroupStore(userDefaults: failingDefaults, fileManager: failingFileManager)

        // Triggers saveGroups -> scheduleAutoBackup -> performAutoBackup
        _ = failingStore.addGroup(name: "TriggerFailure")

        XCTAssertGreaterThan(
            failingFileManager.createDirectoryCallCount,
            0,
            "Expected backupDirectory creation attempts to occur"
        )
    }

    // MARK: - Corrupt Data Recovery

    func testUnreadableGroupsRemainRecoverableAcrossLaunchesUntilExplicitReset() throws {
        let files = IsolatedAppSupportFileManager()
        defer { try? FileManager.default.removeItem(at: files.appSupportURL) }
        let good = AppGroup(name: "Recoverable Group")
        let goodJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(good))
        let original = try JSONSerialization.data(withJSONObject: [goodJSON, ["id": "broken"]])
        userDefaults.set(original, forKey: "ShortcutCycle.Groups")
        let damaged = GroupStore(userDefaults: userDefaults, saveDebounceInterval: 60, fileManager: files)
        XCTAssertTrue(damaged.needsGroupRecovery)
        XCTAssertTrue(damaged.groups.isEmpty)
        XCTAssertNil(damaged.selectedGroupId)
        let archive = try XCTUnwrap(damaged.recoveryFileURL)
        XCTAssertEqual(try Data(contentsOf: archive), original)
        XCTAssertFalse(archive.lastPathComponent.hasPrefix("backup "))

        let existing = KeyboardShortcuts.Shortcut(.f19)
        KeyboardShortcuts.setShortcut(existing, for: good.shortcutName)
        defer { KeyboardShortcuts.setShortcut(nil, for: good.shortcutName) }
        _ = damaged.addGroup(name: "Transient edit")
        damaged.deleteGroup(good)
        damaged.moveGroups(from: IndexSet(integer: 0), to: 1)
        damaged.configurationDidChange()
        NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: nil)
        XCTAssertEqual(KeyboardShortcuts.getShortcut(for: good.shortcutName), existing)
        XCTAssertThrowsError(try damaged.exportData())
        guard case .error = damaged.manualBackup() else { return XCTFail("Recovery must block misleading backups") }
        XCTAssertEqual(userDefaults.data(forKey: "ShortcutCycle.Groups"), original)

        let reopened = GroupStore(userDefaults: userDefaults, saveDebounceInterval: 60, fileManager: files)
        XCTAssertTrue(reopened.needsGroupRecovery)
        XCTAssertEqual(reopened.recoveryFileURL, archive)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: reopened.backupDirectory.path).count, 1)
        try FileManager.default.removeItem(at: archive)
        try reopened.recoverWithDefaultGroups()
        XCTAssertFalse(reopened.needsGroupRecovery)
        XCTAssertEqual(try Data(contentsOf: archive), original)
        let replacement = try XCTUnwrap(userDefaults.data(forKey: "ShortcutCycle.Groups"))
        XCTAssertEqual(try JSONDecoder().decode([AppGroup].self, from: replacement).map(\.name), ["Browsers", "Chat"])
        let initialIDs = reopened.groups.map(\.id)
        try reopened.recoverWithDefaultGroups()
        XCTAssertEqual(reopened.groups.map(\.id), initialIDs)
    }

    func testRecoveryRequiresPreservationBeforeReplacingGroupsOrShortcuts() throws {
        let original = Data("unreadable".utf8)
        userDefaults.set(original, forKey: "ShortcutCycle.Groups")
        let damaged = GroupStore(userDefaults: userDefaults, fileManager: FailingCreateDirectoryFileManager())
        XCTAssertNil(damaged.recoveryFileURL)
        XCTAssertThrowsError(try damaged.recoverWithDefaultGroups())
        let group = AppGroup(name: "From backup")
        let payload = SettingsExport(groups: [group])
        guard case .recoveryPreservationFailed = damaged.applyImport(payload, validatingShortcutsWith: { _, _ in
            XCTFail("Shortcut writes cannot begin before preserving the primary preference")
            return nil
        }) else { return XCTFail("Expected failed preservation") }
        XCTAssertTrue(damaged.needsGroupRecovery)
        XCTAssertEqual(userDefaults.data(forKey: "ShortcutCycle.Groups"), original)
        userDefaults.removeObject(forKey: "ShortcutCycle.Groups")
        XCTAssertThrowsError(try damaged.recoverWithDefaultGroups())
        XCTAssertTrue(damaged.needsGroupRecovery)
    }

    func testConfirmedImportRecoversNonDataPreferenceAndPreservesIt() throws {
        let files = IsolatedAppSupportFileManager()
        defer { try? FileManager.default.removeItem(at: files.appSupportURL) }
        let original = ["legacy": "recoverable text"]
        userDefaults.set(original, forKey: "ShortcutCycle.Groups")
        let damaged = GroupStore(userDefaults: userDefaults, saveDebounceInterval: 60, fileManager: files)
        let copy = try Data(contentsOf: XCTUnwrap(damaged.recoveryFileURL))
        XCTAssertEqual(try PropertyListSerialization.propertyList(from: copy, options: [], format: nil) as? [String: String], original)

        let group = AppGroup(name: "Restored")
        let payload = SettingsExport(groups: [group], shortcuts: [group.id.uuidString: ShortcutData(KeyboardShortcuts.Shortcut(.f18))])
        defer { KeyboardShortcuts.setShortcut(nil, for: group.shortcutName) }
        XCTAssertEqual(damaged.applyImport(payload) { _, _ in .invalidShortcut }, .rejected(.invalidShortcut))
        XCTAssertTrue(damaged.needsGroupRecovery)
        XCTAssertEqual(userDefaults.dictionary(forKey: "ShortcutCycle.Groups") as? [String: String], original)
        XCTAssertEqual(damaged.applyImport(payload) { _, _ in nil }, .applied)
        XCTAssertFalse(damaged.needsGroupRecovery)
        XCTAssertEqual(damaged.groups.map(\.name), ["Restored"])
        let persisted = try XCTUnwrap(userDefaults.data(forKey: "ShortcutCycle.Groups"))
        XCTAssertEqual(try JSONDecoder().decode([AppGroup].self, from: persisted).map(\.id), [group.id])
    }

    // MARK: - Apply Import

    func testApplyImportDirectly() {
        let group = AppGroup(name: "Direct Import", apps: [
            AppItem(bundleIdentifier: "com.direct.app", name: "Direct")
        ])
        let payload = SettingsExport(groups: [group])

        _ = store.applyImport(payload) { _, _ in nil }

        XCTAssertEqual(store.groups.count, 1)
        XCTAssertEqual(store.groups[0].name, "Direct Import")
        XCTAssertEqual(store.selectedGroupId, store.groups.first?.id)
    }

    func testApplyImportRejectsUnsupportedDecodedVersionsWithoutMutatingState() throws {
        let existingGroups = store.groups
        let existingSelection = store.selectedGroupId
        let existingGroup = existingGroups[0]
        let existingShortcut = KeyboardShortcuts.Shortcut(.f20)
        let importedGroup = AppGroup(name: "Unsupported Version")
        let defaults = UserDefaults.standard
        let originalShowHUD = defaults.object(forKey: "showHUD")
        defaults.set(true, forKey: "showHUD")
        KeyboardShortcuts.setShortcut(existingShortcut, for: existingGroup.shortcutName)

        defer {
            if let originalShowHUD {
                defaults.set(originalShowHUD, forKey: "showHUD")
            } else {
                defaults.removeObject(forKey: "showHUD")
            }
            KeyboardShortcuts.setShortcut(nil, for: existingGroup.shortcutName)
            KeyboardShortcuts.setShortcut(nil, for: importedGroup.shortcutName)
        }

        let payload = SettingsExport(
            groups: [importedGroup],
            settings: AppSettings(showHUD: false, showShortcutInHUD: true),
            shortcuts: [
                importedGroup.id.uuidString: ShortcutData(
                    KeyboardShortcuts.Shortcut(.one, modifiers: [.option])
                )
            ]
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let encodedPayload = try encoder.encode(payload)
        var json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: encodedPayload) as? [String: Any]
        )
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        for unsupportedVersion in [1, 2, SettingsExport.currentVersion + 1] {
            json["version"] = unsupportedVersion
            let data = try JSONSerialization.data(withJSONObject: json)
            let decodedPayload = try decoder.decode(SettingsExport.self, from: data)

            XCTAssertEqual(
                store.applyImport(decodedPayload) { _, _ in nil },
                .invalidVersion
            )
            XCTAssertEqual(store.groups, existingGroups)
            XCTAssertEqual(store.selectedGroupId, existingSelection)
            XCTAssertTrue(defaults.bool(forKey: "showHUD"))
            XCTAssertEqual(
                KeyboardShortcuts.getShortcut(for: existingGroup.shortcutName),
                existingShortcut
            )
            XCTAssertNil(KeyboardShortcuts.getShortcut(for: importedGroup.shortcutName))
        }
    }

    func testApplyImportWithSettings() {
        let defaults = UserDefaults.standard
        let originalShowHUD = defaults.object(forKey: "showHUD")
        defer {
            if let v = originalShowHUD { defaults.set(v, forKey: "showHUD") } else { defaults.removeObject(forKey: "showHUD") }
        }

        let settings = AppSettings(showHUD: false, showShortcutInHUD: true)
        let payload = SettingsExport(groups: [AppGroup(name: "G")], settings: settings)

        _ = store.applyImport(payload) { _, _ in nil }

        XCTAssertEqual(defaults.bool(forKey: "showHUD"), false)
    }

    func testApplyImportWithShortcuts() {
        let group = AppGroup(name: "With Shortcuts")
        let shortcuts: [String: ShortcutData] = [
            group.id.uuidString: ShortcutData(carbonKeyCode: 0, carbonModifiers: 256)
        ]
        let payload = SettingsExport(groups: [group], shortcuts: shortcuts)

        // Should not crash
        _ = store.applyImport(payload) { _, _ in nil }

        XCTAssertEqual(store.groups.count, 1)
    }

    func testRestoreReadsReservationsOncePerPassAndRechecksAfterPreview() {
        let originalGroups = store.groups
        let originalShortcut = KeyboardShortcuts.Shortcut(.f20)
        KeyboardShortcuts.setShortcut(originalShortcut, for: originalGroups[0].shortcutName)
        let keys: [KeyboardShortcuts.Key] = [.one, .two, .three, .four, .five, .six, .seven, .eight, .nine]
        let groups = keys.indices.map { AppGroup(name: "Imported \($0)") }
        let assignments = zip(groups, keys).map { group, key in
            (group.id.uuidString, ShortcutData(KeyboardShortcuts.Shortcut(key, modifiers: .option)))
        }
        let backup = SettingsExport(groups: groups, shortcuts: Dictionary(uniqueKeysWithValues: assignments))
        var reserved: Set<KeyboardShortcuts.Shortcut> = []
        var reads = 0
        let loadContext = { @MainActor in
            reads += 1
            return ShortcutReservationValidator.Context(
                mainMenu: nil,
                systemShortcuts: reserved,
                operatingSystemVersion: OperatingSystemVersion(majorVersion: 14, minorVersion: 0, patchVersion: 0),
                isSandboxed: false
            )
        }

        let preview = ShortcutReservationValidator.makeImportValidator(loadContext: loadContext)
        XCTAssertNil(backup.shortcutRejection(validatingWith: preview))
        XCTAssertEqual(reads, 1)

        // A newly reserved final shortcut must reject the entire restore.
        let lastShortcut = KeyboardShortcuts.Shortcut(.nine, modifiers: .option)
        reserved.insert(lastShortcut)
        let result = store.applyImport(
            backup,
            validatingShortcutsWith: ShortcutReservationValidator.makeImportValidator(loadContext: loadContext)
        )
        XCTAssertEqual(reads, 2)
        let conflict = ShortcutAssignmentConflict(shortcut: lastShortcut, owner: .appCommand(titleKey: "macOS"))
        XCTAssertEqual(result, .rejected(.conflict(conflict)))
        XCTAssertEqual(store.groups, originalGroups)
        XCTAssertEqual(KeyboardShortcuts.getShortcut(for: originalGroups[0].shortcutName), originalShortcut)
        XCTAssertTrue(groups.allSatisfy { KeyboardShortcuts.getShortcut(for: $0.shortcutName) == nil })
    }

    func testApplyImportRejectionLeavesExistingStateUntouched() {
        let existingGroups = store.groups
        let existingGroup = existingGroups[0]
        let existingShortcut = KeyboardShortcuts.Shortcut(.f20)
        KeyboardShortcuts.setShortcut(existingShortcut, for: existingGroup.shortcutName)
        let importedGroup = AppGroup(name: "Rejected Import")
        let shortcut = KeyboardShortcuts.Shortcut(.a, modifiers: [.command])
        let payload = SettingsExport(
            groups: [importedGroup],
            shortcuts: [importedGroup.id.uuidString: ShortcutData(shortcut)]
        )
        defer {
            KeyboardShortcuts.setShortcut(nil, for: existingGroup.shortcutName)
            KeyboardShortcuts.setShortcut(nil, for: importedGroup.shortcutName)
        }

        let result = store.applyImport(payload) { candidate, _ in
            .conflict(
                ShortcutAssignmentConflict(
                    shortcut: candidate,
                    owner: .appCommand(titleKey: "Reserved")
                )
            )
        }

        XCTAssertEqual(
            result,
            .rejected(
                .conflict(
                    ShortcutAssignmentConflict(
                        shortcut: shortcut,
                        owner: .appCommand(titleKey: "Reserved")
                    )
                )
            )
        )
        XCTAssertEqual(store.groups, existingGroups)
        XCTAssertEqual(
            KeyboardShortcuts.getShortcut(for: existingGroup.shortcutName),
            existingShortcut
        )
        XCTAssertNil(KeyboardShortcuts.getShortcut(for: importedGroup.shortcutName))
    }

    func testApplyImportClearsOmittedShortcutForSameGroupID() {
        let existingGroup = store.groups[0]
        KeyboardShortcuts.setShortcut(
            .init(.f20),
            for: existingGroup.shortcutName
        )
        defer { KeyboardShortcuts.setShortcut(nil, for: existingGroup.shortcutName) }

        let result = store.applyImport(
            SettingsExport(groups: [existingGroup])
        ) { _, _ in nil }

        XCTAssertEqual(result, .applied)
        XCTAssertNil(KeyboardShortcuts.getShortcut(for: existingGroup.shortcutName))
    }

    func testApplyImportClearsHistoricalOrphanedGroupShortcut() {
        let orphanedGroup = AppGroup(name: "Historical Orphan")
        let importedGroup = AppGroup(name: "Imported")
        KeyboardShortcuts.setShortcut(.init(.f20), for: orphanedGroup.shortcutName)
        defer { KeyboardShortcuts.setShortcut(nil, for: orphanedGroup.shortcutName) }

        let result = store.applyImport(
            SettingsExport(groups: [importedGroup])
        ) { _, _ in nil }

        XCTAssertEqual(result, .applied)
        XCTAssertNil(KeyboardShortcuts.getShortcut(for: orphanedGroup.shortcutName))
    }

    // MARK: - Rename Non-existent Group

    func testRenameNonexistentGroupIsNoOp() {
        let phantom = AppGroup(name: "Ghost")
        let countBefore = store.groups.count

        store.renameGroup(phantom, newName: "New Name")

        XCTAssertEqual(store.groups.count, countBefore)
        XCTAssertFalse(store.groups.contains(where: { $0.name == "New Name" }))
    }

    // MARK: - Toggle Non-existent Group

    func testToggleNonexistentGroupIsNoOp() {
        let phantom = AppGroup(name: "Ghost")
        let countBefore = store.groups.count

        store.toggleGroupEnabled(phantom)

        XCTAssertEqual(store.groups.count, countBefore)
    }

    // MARK: - Remove/Move App on Non-existent Group

    func testRemoveAppFromNonexistentGroup() {
        let app = AppItem(bundleIdentifier: "com.test", name: "T")
        // Should not crash
        store.removeApp(app, from: UUID())
    }

    func testMoveAppInNonexistentGroup() {
        // Should not crash
        store.moveApp(in: UUID(), from: IndexSet(integer: 0), to: 1)
    }

    // MARK: - Selected Group Setter with Nil

    func testSelectedGroupSetterWithNonexistentGroup() {
        let phantom = AppGroup(name: "Ghost")
        let originalName = store.groups.first?.name

        store.selectedGroup = phantom

        // Should not modify any existing group
        XCTAssertEqual(store.groups.first?.name, originalName)
    }

    // MARK: - Debounced Auto-Backup

    func testScheduleAutoBackupCreatesBackup() {
        // Adding a group triggers scheduleAutoBackup → immediate first save
        _ = store.addGroup(name: "AutoSave")

        // The first change should trigger an immediate backup (no debounce timer yet)
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: store.backupDirectory, includingPropertiesForKeys: nil))?.filter {
            $0.lastPathComponent.hasPrefix("backup ") && $0.pathExtension == "json"
        } ?? []
        XCTAssertGreaterThanOrEqual(files.count, 1)
    }

    func testMultipleRapidChangesDebounce() {
        // First change triggers immediate backup
        _ = store.addGroup(name: "Rapid1")

        let fm = FileManager.default
        let countAfterFirst = ((try? fm.contentsOfDirectory(at: store.backupDirectory, includingPropertiesForKeys: nil))?.filter {
            $0.lastPathComponent.hasPrefix("backup ") && $0.pathExtension == "json"
        } ?? []).count

        // Subsequent rapid changes should be debounced (not create immediate backups)
        _ = store.addGroup(name: "Rapid2")
        _ = store.addGroup(name: "Rapid3")

        let countAfterRapid = ((try? fm.contentsOfDirectory(at: store.backupDirectory, includingPropertiesForKeys: nil))?.filter {
            $0.lastPathComponent.hasPrefix("backup ") && $0.pathExtension == "json"
        } ?? []).count

        // Debounce means the count should not increase for each rapid change
        XCTAssertEqual(countAfterRapid, countAfterFirst)

        // But flushing should create the backup
        store.flushPendingBackup()

        let countAfterFlush = ((try? fm.contentsOfDirectory(at: store.backupDirectory, includingPropertiesForKeys: nil))?.filter {
            $0.lastPathComponent.hasPrefix("backup ") && $0.pathExtension == "json"
        } ?? []).count

        XCTAssertGreaterThanOrEqual(countAfterFlush, countAfterFirst)
    }

    // MARK: - MRU Order

    func testMRUOrderNilByDefault() {
        let group = store.groups.first!
        XCTAssertNil(group.mruOrder)
    }

    func testUpdateMRUOrder() {
        let groupId = store.groups.first!.id
        let app1 = AppItem(bundleIdentifier: "com.test.1", name: "App 1")
        let app2 = AppItem(bundleIdentifier: "com.test.2", name: "App 2")
        store.addApp(app1, to: groupId)
        store.addApp(app2, to: groupId)

        store.updateMRUOrder(activatedId: "com.test.2", activatedBundleId: "com.test.2", for: groupId, liveItemIds: Set(["com.test.1", "com.test.2"]))

        let group = store.groups.first(where: { $0.id == groupId })
        XCTAssertEqual(group?.mruOrder, ["com.test.2"])
    }

    func testUpdateMRUOrderDoesNotScheduleAutoBackup() {
        let fm = FileManager.default
        let groupId = store.groups.first!.id

        let countBefore = ((try? fm.contentsOfDirectory(at: store.backupDirectory, includingPropertiesForKeys: nil))?.filter {
            $0.lastPathComponent.hasPrefix("backup ") && $0.pathExtension == "json"
        } ?? []).count

        store.updateMRUOrder(
            activatedId: "com.runtime.app::1",
            activatedBundleId: "com.runtime.app",
            for: groupId,
            liveItemIds: Set(["com.runtime.app::1"])
        )
        store.flushPendingBackup()

        let countAfter = ((try? fm.contentsOfDirectory(at: store.backupDirectory, includingPropertiesForKeys: nil))?.filter {
            $0.lastPathComponent.hasPrefix("backup ") && $0.pathExtension == "json"
        } ?? []).count

        XCTAssertEqual(countAfter, countBefore)
    }

    func testUpdateMRUOrderMovesToFront() {
        let groupId = store.groups.first!.id
        let app1 = AppItem(bundleIdentifier: "com.test.1", name: "App 1")
        let app2 = AppItem(bundleIdentifier: "com.test.2", name: "App 2")
        let app3 = AppItem(bundleIdentifier: "com.test.3", name: "App 3")
        store.addApp(app1, to: groupId)
        store.addApp(app2, to: groupId)
        store.addApp(app3, to: groupId)

        let liveIds: Set<String> = ["com.test.1", "com.test.2", "com.test.3"]
        store.updateMRUOrder(activatedId: "com.test.1", activatedBundleId: "com.test.1", for: groupId, liveItemIds: liveIds)
        store.updateMRUOrder(activatedId: "com.test.3", activatedBundleId: "com.test.3", for: groupId, liveItemIds: liveIds)
        store.updateMRUOrder(activatedId: "com.test.1", activatedBundleId: "com.test.1", for: groupId, liveItemIds: liveIds)

        let group = store.groups.first(where: { $0.id == groupId })
        XCTAssertEqual(group?.mruOrder, ["com.test.1", "com.test.3"])
    }

    func testUpdateMRUOrderFiltersStale() {
        let groupId = store.groups.first!.id
        let app1 = AppItem(bundleIdentifier: "com.test.1", name: "App 1")
        let app2 = AppItem(bundleIdentifier: "com.test.2", name: "App 2")
        store.addApp(app1, to: groupId)
        store.addApp(app2, to: groupId)

        store.updateMRUOrder(activatedId: "com.test.1", activatedBundleId: "com.test.1", for: groupId, liveItemIds: Set(["com.test.1", "com.test.2"]))
        store.updateMRUOrder(activatedId: "com.test.2", activatedBundleId: "com.test.2", for: groupId, liveItemIds: Set(["com.test.1", "com.test.2"]))

        // Remove app1 from the group
        store.removeApp(app1, from: groupId)

        // Update MRU — com.test.1 should be filtered out (not in valid bundle IDs, not live)
        store.updateMRUOrder(activatedId: "com.test.2", activatedBundleId: "com.test.2", for: groupId, liveItemIds: Set(["com.test.2"]))

        let group = store.groups.first(where: { $0.id == groupId })
        XCTAssertEqual(group?.mruOrder, ["com.test.2"])
    }

    func testUpdateMRUOrderPersistsAcrossInstances() {
        let groupId = store.groups.first!.id
        let app = AppItem(bundleIdentifier: "com.test.1", name: "App 1")
        store.addApp(app, to: groupId)
        store.updateMRUOrder(activatedId: "com.test.1", activatedBundleId: "com.test.1", for: groupId, liveItemIds: Set(["com.test.1"]))

        let store2 = GroupStore(userDefaults: userDefaults)
        let group = store2.groups.first(where: { $0.id == groupId })
        XCTAssertEqual(group?.mruOrder, ["com.test.1"])
    }

    func testUpdateMRUOrderNonexistentGroup() {
        // Should not crash
        store.updateMRUOrder(activatedId: "com.test", activatedBundleId: "com.test", for: UUID(), liveItemIds: Set(["com.test"]))
    }

    func testExportImportPreservesMRUOrder() throws {
        let groupId = store.groups.first!.id
        let app = AppItem(bundleIdentifier: "com.test.1", name: "App 1")
        store.addApp(app, to: groupId)
        store.updateMRUOrder(activatedId: "com.test.1", activatedBundleId: "com.test.1", for: groupId, liveItemIds: Set(["com.test.1"]))

        let data = try store.exportData()

        let freshDefaults = UserDefaults(suiteName: "TestMRUExport")!
        freshDefaults.removePersistentDomain(forName: "TestMRUExport")
        let freshStore = GroupStore(userDefaults: freshDefaults)
        defer {
            try? FileManager.default.removeItem(at: freshStore.backupDirectory)
            freshDefaults.removePersistentDomain(forName: "TestMRUExport")
        }

        _ = try freshStore.importData(data) { _, _ in nil }

        let importedGroup = freshStore.groups.first(where: { $0.id == groupId })
        XCTAssertEqual(importedGroup?.mruOrder, ["com.test.1"])
    }

    func testUpdateMRUOrderCompositeIdPersistence() {
        let groupId = store.groups.first!.id
        let app = AppItem(bundleIdentifier: "com.chrome", name: "Chrome")
        store.addApp(app, to: groupId)

        // Store composite ID
        store.updateMRUOrder(activatedId: "com.chrome::200", activatedBundleId: "com.chrome", for: groupId, liveItemIds: Set(["com.chrome::200"]))

        let group = store.groups.first(where: { $0.id == groupId })
        XCTAssertEqual(group?.mruOrder, ["com.chrome::200"])

        // Verify persistence
        let store2 = GroupStore(userDefaults: userDefaults)
        let group2 = store2.groups.first(where: { $0.id == groupId })
        XCTAssertEqual(group2?.mruOrder, ["com.chrome::200"])
    }

    func testUpdateMRUOrderCompositeFiltering() {
        let groupId = store.groups.first!.id
        let app1 = AppItem(bundleIdentifier: "com.chrome", name: "Chrome")
        let app2 = AppItem(bundleIdentifier: "com.firefox", name: "Firefox")
        store.addApp(app1, to: groupId)
        store.addApp(app2, to: groupId)

        store.updateMRUOrder(activatedId: "com.chrome::100", activatedBundleId: "com.chrome", for: groupId, liveItemIds: Set(["com.chrome::100", "com.firefox::200"]))
        store.updateMRUOrder(activatedId: "com.firefox::200", activatedBundleId: "com.firefox", for: groupId, liveItemIds: Set(["com.chrome::100", "com.firefox::200"]))

        // Remove chrome from group — composite entries for chrome should be filtered
        store.removeApp(app1, from: groupId)
        store.updateMRUOrder(activatedId: "com.firefox::200", activatedBundleId: "com.firefox", for: groupId, liveItemIds: Set(["com.firefox::200"]))

        let group = store.groups.first(where: { $0.id == groupId })
        XCTAssertEqual(group?.mruOrder, ["com.firefox::200"])
    }

    func testFlushWithNoPendingBackupIsNoOp() {
        // Create a fresh store, don't make any changes
        let freshDefaults = UserDefaults(suiteName: "TestFlushNoOp")!
        freshDefaults.removePersistentDomain(forName: "TestFlushNoOp")
        let freshStore = GroupStore(userDefaults: freshDefaults)
        defer {
            try? FileManager.default.removeItem(at: freshStore.backupDirectory)
            freshDefaults.removePersistentDomain(forName: "TestFlushNoOp")
        }

        // Flush with nothing pending — should not crash or create files
        freshStore.flushPendingBackup()
    }

    // MARK: - Termination Observer

    func testTerminationObserverFlushesBackup() {
        let freshDefaults = UserDefaults(suiteName: "TestTermination")!
        freshDefaults.removePersistentDomain(forName: "TestTermination")
        let freshStore = GroupStore(userDefaults: freshDefaults)
        defer {
            try? FileManager.default.removeItem(at: freshStore.backupDirectory)
            freshDefaults.removePersistentDomain(forName: "TestTermination")
        }

        // First change triggers immediate backup
        _ = freshStore.addGroup(name: "First")

        // Second change within debounce window leaves backup pending
        _ = freshStore.addGroup(name: "Second")

        let fm = FileManager.default
        let countBefore = ((try? fm.contentsOfDirectory(at: freshStore.backupDirectory, includingPropertiesForKeys: nil))?.filter {
            $0.lastPathComponent.hasPrefix("backup ") && $0.pathExtension == "json"
        } ?? []).count

        // Post will-terminate to trigger the observer callback
        NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: nil)

        let countAfter = ((try? fm.contentsOfDirectory(at: freshStore.backupDirectory, includingPropertiesForKeys: nil))?.filter {
            $0.lastPathComponent.hasPrefix("backup ") && $0.pathExtension == "json"
        } ?? []).count

        XCTAssertGreaterThan(countAfter, countBefore)
    }

    // MARK: - contentEqual decode-failure fallback

    func testContentEqualFallbackOnInvalidJSON() throws {
        let files = IsolatedAppSupportFileManager()
        defer { try? FileManager.default.removeItem(at: files.appSupportURL) }
        let freshStore = GroupStore(userDefaults: userDefaults, fileManager: files, autoBackupEnabled: false)
        let damaged = freshStore.backupDirectory.appendingPathComponent("backup 2026-01-01 00-00-00.json")
        let original = Data("not json".utf8)
        try original.write(to: damaged)
        XCTAssertEqual(freshStore.manualBackup(), .saved)
        let history = URLCommandFileValidation.sortedBackupFiles(in: freshStore.backupDirectory)
        XCTAssertEqual(history.count, 2)
        XCTAssertEqual(try Data(contentsOf: damaged), original)
        let latest = try XCTUnwrap(history.first)
        let saved = try SettingsExport.validate(data: Data(contentsOf: latest)).get()
        XCTAssertEqual(saved.groups.map(\.id), freshStore.groups.map(\.id))
    }

    // MARK: - Cleanup old backups

    func testCleanupOldBackupsEnforcesRetention() {
        let freshDefaults = UserDefaults(suiteName: "TestCleanup")!
        freshDefaults.removePersistentDomain(forName: "TestCleanup")
        let freshStore = GroupStore(userDefaults: freshDefaults)
        defer {
            try? FileManager.default.removeItem(at: freshStore.backupDirectory)
            freshDefaults.removePersistentDomain(forName: "TestCleanup")
        }

        // Create 150 fake backup files with staggered timestamps
        let fm = FileManager.default
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH-mm-ss"

        for i in 0..<150 {
            let date = Date().addingTimeInterval(Double(-i * 10))
            let name = "backup \(formatter.string(from: date)).json"
            let url = freshStore.backupDirectory.appendingPathComponent(name)
            try? "{}".data(using: .utf8)!.write(to: url)
        }

        // Trigger a real backup which also runs cleanupOldBackups
        _ = freshStore.addGroup(name: "Trigger Cleanup")
        freshStore.flushPendingBackup()

        let files = (try? fm.contentsOfDirectory(at: freshStore.backupDirectory, includingPropertiesForKeys: nil))?.filter {
            $0.lastPathComponent.hasPrefix("backup ") && $0.pathExtension == "json"
        } ?? []

        // After cleanup, file count should be capped at ~100
        XCTAssertLessThanOrEqual(files.count, 101)
    }

    // MARK: - Timer debounce callback

    func testTimerDebounceCallbackFires() {
        let suiteName = "TestTimerDebounce-\(UUID().uuidString)"
        let freshDefaults = UserDefaults(suiteName: suiteName)!
        freshDefaults.removePersistentDomain(forName: suiteName)
        let isolatedFileManager = IsolatedAppSupportFileManager()
        let freshStore = GroupStore(
            userDefaults: freshDefaults,
            backupDebounceInterval: 0.2,
            fileManager: isolatedFileManager
        )
        defer {
            try? FileManager.default.removeItem(at: isolatedFileManager.appSupportURL)
            freshDefaults.removePersistentDomain(forName: suiteName)
        }

        // Establish baseline backup state.
        _ = freshStore.addGroup(name: "First")
        freshStore.flushPendingBackup()

        // Second change should be persisted by the debounce timer callback.
        _ = freshStore.addGroup(name: "Second")
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))

        // If timer backup already ran, manual backup sees no change.
        XCTAssertEqual(freshStore.manualBackup(), .noChange)
    }
}

// Make ManualBackupResult equatable for test assertions
extension ManualBackupResult: Equatable {
    public static func == (lhs: ManualBackupResult, rhs: ManualBackupResult) -> Bool {
        switch (lhs, rhs) {
        case (.saved, .saved): return true
        case (.noChange, .noChange): return true
        case (.error(let a), .error(let b)): return a == b
        default: return false
        }
    }
}
