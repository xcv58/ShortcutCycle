import Foundation
import CryptoKit
import Darwin
import SwiftUI
import Combine
import KeyboardShortcuts

public enum ManualBackupResult {
    case saved, noChange, error(String)
}

public enum SettingsImportResult: Equatable {
    case applied
    case rejected(ShortcutAssignmentRejection)
    case invalidVersion
    case recoveryPreservationFailed(String)
}

/// Observable store for managing app groups with persistence
@MainActor
public class GroupStore: ObservableObject {
    public static let shared = GroupStore()
    
    @Published public internal(set) var groups: [AppGroup] = []
    @Published public private(set) var needsGroupRecovery = false
    public private(set) var recoveryFileURL: URL?
    @Published public var selectedGroupId: UUID?
    @Published public var isAddingGroup = false
    @Published public var columnVisibility: NavigationSplitViewVisibility = .all
    
    private let saveKey = "ShortcutCycle.Groups"
    private let userDefaults: UserDefaults
    private let fileManager: FileManager
    private let saveDebounceInterval: TimeInterval
    private let performsImmediateAutoBackupOnFirstChange: Bool
    private let autoBackupEnabled: Bool

    private var saveTimer: Timer?
    private var savePending = false
    private var pendingSaveTriggersAutoBackup = false
    
    // Debounce timer for auto-backup (60 seconds)
    private var backupTimer: Timer?
    private var backupPending = false
    private let backupDebounceInterval: TimeInterval
    private var lastBackupTime: Date = .distantPast

    // Public so the app target and tests can construct stores with custom dependencies
    // from the separate ShortcutCycleCore module.
    public init(
        userDefaults: UserDefaults = .standard,
        backupDebounceInterval: TimeInterval = 60.0,
        saveDebounceInterval: TimeInterval? = nil,
        fileManager: FileManager = .default,
        autoBackupEnabled: Bool = true
    ) {
        self.userDefaults = userDefaults
        self.backupDebounceInterval = backupDebounceInterval
        self.saveDebounceInterval = saveDebounceInterval ?? (userDefaults === UserDefaults.standard ? 0.25 : 0.0)
        self.performsImmediateAutoBackupOnFirstChange = userDefaults !== UserDefaults.standard
        self.fileManager = fileManager
        self.autoBackupEnabled = autoBackupEnabled
        loadGroups()
        setupTerminationObserver()
    }
    
    /// Setup observer to backup when app terminates
    private func setupTerminationObserver() {
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            // Must run synchronously on main thread before app exits
            guard let self = self else { return }
            MainActor.assumeIsolated {
                self.flushPendingSave()
                self.flushPendingBackup()
            }
        }
    }

    public func flushPendingSave() {
        guard savePending else { return }
        let triggerAutoBackup = pendingSaveTriggersAutoBackup
        saveTimer?.invalidate()
        saveTimer = nil
        savePending = false
        pendingSaveTriggersAutoBackup = false
        persistGroups(triggerAutoBackup: triggerAutoBackup)
    }

    /// Force immediate backup if one is pending (public for testing)
    public func flushPendingBackup() {
        guard backupPending else { return }
        backupTimer?.invalidate()
        backupTimer = nil
        performAutoBackup()
    }
    
    public var selectedGroup: AppGroup? {
        get {
            groups.first { $0.id == selectedGroupId }
        }
        set {
            if let newValue = newValue,
               let index = groups.firstIndex(where: { $0.id == newValue.id }) {
                groups[index] = newValue
                saveGroups()
            }
        }
    }
    
    // MARK: - CRUD Operations
    
    public func addGroup(name: String) -> AppGroup {
        let group = AppGroup(name: name)
        guard !needsGroupRecovery else { return group }
        groups.append(group)
        selectedGroupId = group.id
        saveGroups()
        return group
    }
    
    public func deleteGroup(_ group: AppGroup) {
        guard !needsGroupRecovery else { return }
        KeyboardShortcuts.setShortcut(nil, for: group.shortcutName)
        groups.removeAll { $0.id == group.id }
        if selectedGroupId == group.id {
            selectedGroupId = groups.first?.id
        }
        saveGroups()
        
        // Update shortcuts immediately
        NotificationCenter.default.post(name: .shortcutsNeedUpdate, object: nil)
    }
    
    public func updateGroup(_ group: AppGroup) {
        if let index = groups.firstIndex(where: { $0.id == group.id }) {
            // Prevent redundant saves if group hasn't changed
            if groups[index] != group {
                groups[index] = group
                saveGroups()
            }
        }
    }
    
    public func moveGroups(from source: IndexSet, to destination: Int) {
        guard !needsGroupRecovery else { return }
        groups.move(fromOffsets: source, toOffset: destination)
        saveGroups()
    }
    
    // MARK: - App Management
    
    public func addApp(_ app: AppItem, to groupId: UUID) {
        if let index = groups.firstIndex(where: { $0.id == groupId }) {
            groups[index].addApp(app)
            saveGroups()
        }
    }
    
    public func removeApp(_ app: AppItem, from groupId: UUID) {
        if let index = groups.firstIndex(where: { $0.id == groupId }) {
            groups[index].removeApp(app)
            saveGroups()
        }
    }
    
    public func moveApp(in groupId: UUID, from source: IndexSet, to destination: Int) {
        if let index = groups.firstIndex(where: { $0.id == groupId }) {
            groups[index].moveApp(from: source, to: destination)
            saveGroups()
        }
    }

    public func replaceApps(in groupId: UUID, with apps: [AppItem]) {
        if let index = groups.firstIndex(where: { $0.id == groupId }) {
            guard groups[index].apps != apps else { return }
            groups[index].apps = apps
            groups[index].lastModified = Date()
            saveGroups()
        }
    }
    
    // MARK: - Shortcut Management

    /// Apply a validated editor change. KeyboardShortcuts stores the binding outside `groups`.
    public func setGroupShortcut(_ shortcut: KeyboardShortcuts.Shortcut?, for groupId: UUID) -> Bool {
        guard !needsGroupRecovery, let group = groups.first(where: { $0.id == groupId }) else { return false }
        let previous = KeyboardShortcuts.getShortcut(for: group.shortcutName)
        guard previous != shortcut else { return false }

        if let previous {
            rememberShortcut(previous, for: groupId)
        } else {
            // A first assignment has no history change to notify the sidebar.
            objectWillChange.send()
        }
        group.storeShortcut(shortcut)
        configurationDidChange()
        return true
    }

    public func rememberShortcut(_ shortcut: KeyboardShortcuts.Shortcut, for groupId: UUID) {
        guard let index = groups.firstIndex(where: { $0.id == groupId }) else { return }

        let previousHistory = groups[index].recentShortcuts
        groups[index].rememberShortcut(shortcut)

        if groups[index].recentShortcuts != previousHistory {
            saveGroups(triggerAutoBackup: false)
        }
    }
    
    public func updateLastActiveApp(bundleId: String, for groupId: UUID) {
        if let index = groups.firstIndex(where: { $0.id == groupId }) {
            guard groups[index].lastActiveAppBundleId != bundleId else { return }
            groups[index].lastActiveAppBundleId = bundleId
            saveGroups(triggerAutoBackup: false)
        }
    }

    public func updateMRUOrder(activatedId: String, activatedBundleId: String, for groupId: UUID, liveItemIds: Set<String>) {
        guard let index = groups.firstIndex(where: { $0.id == groupId }) else { return }
        let validBundleIds = Set(groups[index].apps.map { $0.bundleIdentifier })
        let newOrder = AppCyclingLogic.updatedMRUOrder(
            currentOrder: groups[index].mruOrder,
            activatedId: activatedId,
            activatedBundleId: activatedBundleId,
            validBundleIds: validBundleIds,
            liveItemIds: liveItemIds
        )
        if groups[index].mruOrder != newOrder {
            groups[index].mruOrder = newOrder
            saveGroups(triggerAutoBackup: false)
        }
    }

    // MARK: - Persistence
    
    private func saveGroups(triggerAutoBackup: Bool = true) {
        guard saveDebounceInterval > 0 else {
            persistGroups(triggerAutoBackup: triggerAutoBackup)
            return
        }

        savePending = true
        pendingSaveTriggersAutoBackup = pendingSaveTriggersAutoBackup || triggerAutoBackup

        saveTimer?.invalidate()
        saveTimer = Timer(timeInterval: saveDebounceInterval, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.flushPendingSave()
            }
        }
        RunLoop.main.add(saveTimer!, forMode: .common)
    }

    private func persistGroups(triggerAutoBackup: Bool) {
        // JSONEncoder.encode cannot fail for [AppGroup] since all types are trivially Codable
        let data = try! JSONEncoder().encode(groups)
        userDefaults.set(data, forKey: saveKey)
        if triggerAutoBackup {
            configurationDidChange()
        }
    }

    /// Call after changing an exported preference or assigning a group shortcut.
    public func configurationDidChange() {
        guard autoBackupEnabled, !needsGroupRecovery else { return }
        backupPending = true

        if backupDebounceInterval <= 0 {
            performAutoBackup()
            return
        }

        let timeSinceLastBackup = Date().timeIntervalSince(lastBackupTime)
        if performsImmediateAutoBackupOnFirstChange,
           backupTimer == nil,
           timeSinceLastBackup > backupDebounceInterval {
            performAutoBackup()
            return
        }

        backupTimer?.invalidate()
        backupTimer = nil

        backupTimer = Timer(timeInterval: backupDebounceInterval, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.performAutoBackup()
                self?.backupTimer = nil
            }
        }
        RunLoop.main.add(backupTimer!, forMode: .common)
    }
    
    /// Actually write the backup file to disk
    private func performAutoBackup() {
        backupPending = false
        lastBackupTime = Date()

        if case .error(let message) = manualBackup() {
            print("Failed to write auto backup: \(message)")
        }
    }

    /// Returns the Data contents of the most recent backup file, if any
    private func mostRecentBackupData() -> Data? {
        guard let latestURL = URLCommandFileValidation.sortedBackupFiles(
            in: backupDirectory, fileManager: fileManager
        ).first else { return nil }
        return try? Data(contentsOf: latestURL)
    }
    
    /// Directory where backups are stored
    public var backupDirectory: URL {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dirName = userDefaults == .standard ? "ShortcutCycle" : "ShortcutCycle-Test"
        let url = appSupport.appendingPathComponent(dirName, isDirectory: true)
        
        // Ensure directory exists
        if !fileManager.fileExists(atPath: url.path) {
            do {
                try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
            } catch {
                print("Failed to create backup directory at \(url.path): \(error)")
            }
        }
        
        return url
    }

    /// Thin old backups using GFS (Grandfather-Father-Son) retention policy.
    /// Keeps more granularity for recent backups, progressively fewer for older ones.
    private func cleanupOldBackups(in directory: URL, preserving newFile: URL) {
        guard let files = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.creationDateKey]) else { return }
        let backupFiles = files
            .filter { $0.lastPathComponent.hasPrefix("backup ") && $0.pathExtension == "json" }
            .map { url -> BackupRetention.TimedFile in
                var date = Date.distantPast
                if let creationDate = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate {
                    date = creationDate
                }
                return BackupRetention.TimedFile(url: url, date: date)
            }

        for url in BackupRetention.filesToDelete(from: backupFiles, preserving: newFile) {
            try? fileManager.removeItem(at: url)
        }
    }
    
    private func loadGroups() {
        guard let storedValue = userDefaults.object(forKey: saveKey) else {
            createDefaultGroups()
            return
        }

        do {
            guard let data = storedValue as? Data else { throw CocoaError(.fileReadCorruptFile) }
            groups = try JSONDecoder().decode([AppGroup].self, from: data)
            selectedGroupId = groups.first?.id
        } catch {
            // Keep the original preference in place across launches. Empty groups
            // prevent switching or editing a configuration we could only partly read.
            needsGroupRecovery = true
            do {
                try preserveUnreadableGroups()
            } catch {
                print("Failed to preserve unreadable groups: \(error)")
            }
        }
    }

    private func preserveUnreadableGroups() throws {
        guard let original = userDefaults.object(forKey: saveKey) else { throw CocoaError(.fileReadNoSuchFile) }
        // Preserve the exact bytes for a group payload. A preference of a different
        // type can still be preserved losslessly as a binary property list.
        let data = try (original as? Data) ?? PropertyListSerialization.data(
            fromPropertyList: original, format: .binary, options: 0
        )
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let url = backupDirectory.appendingPathComponent("unreadable-groups-\(digest).data")
        if (try? Data(contentsOf: url)) != data {
            try data.write(to: url, options: .atomic)
        }
        recoveryFileURL = url
    }

    /// Replace an unreadable configuration only after the user chooses to start over.
    public func recoverWithDefaultGroups() throws {
        guard needsGroupRecovery else { return }
        try preserveUnreadableGroups()
        needsGroupRecovery = false
        createDefaultGroups()
        flushPendingSave()
        NotificationCenter.default.post(name: .shortcutsNeedUpdate, object: nil)
    }

    private func createDefaultGroups() {
        let browsersGroup = AppGroup(name: "Browsers", apps: [])
        let chatGroup = AppGroup(name: "Chat", apps: [])
        
        groups = [browsersGroup, chatGroup]
        selectedGroupId = browsersGroup.id
        saveGroups()
    }
    
    // MARK: - Manual Backup

    public func manualBackup() -> ManualBackupResult {
        do {
            let data = try exportData()
            if let latestBackup = mostRecentBackupData(), contentEqual(data, latestBackup) {
                return .noChange
            }
            try writeBackup(data)
            return .saved
        } catch {
            return .error("Write failed: \(error.localizedDescription)")
        }
    }

    /// Dates remain available for display and retention. Numbered publications
    /// keep their order across clock corrections, coarse timestamps and relaunches.
    func writeBackup(_ data: Data) throws {
        let directory = backupDirectory
        let staged = directory.appendingPathComponent(".\(UUID().uuidString).tmp")
        try data.write(to: staged, options: .withoutOverwriting)
        let published = try publishStagedBackup(staged)
        cleanupOldBackups(in: directory, preserving: published)
    }

    func publishStagedBackup(_ staged: URL) throws -> URL {
        let directory = staged.deletingLastPathComponent()
        do {
            // Serialize sequence allocation and publication across app processes.
            // Closing this descriptor also releases the lock if the process exits.
            let descriptor = open(directory.path, O_RDONLY | O_EXLOCK | O_CLOEXEC)
            guard descriptor >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
            defer { close(descriptor) }

            let names = try fileManager.contentsOfDirectory(atPath: directory.path)
            let latest = names.compactMap(BackupRetention.TimedFile.publicationSequence(in:)).max() ?? 0
            guard latest < UInt64.max else { throw CocoaError(.fileWriteInvalidFileName) }
            // Deleting the newest file can free its ordinal. A distinct identity
            // keeps saved restore-by-name links tied to their original contents.
            let filename = "backup checkpoint-\(latest + 1)_\(UUID().uuidString).json"
            let destination = directory.appendingPathComponent(filename)
            guard renamex_np(staged.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
            return destination
        } catch {
            try? fileManager.removeItem(at: staged)
            throw error
        }
    }

    /// Compare two export payloads ignoring the exportDate field
    private func contentEqual(_ a: Data, _ b: Data) -> Bool {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let ea = try? decoder.decode(SettingsExport.self, from: a),
              let eb = try? decoder.decode(SettingsExport.self, from: b) else {
            return a == b
        }
        return normalizedGroupsForBackupComparison(ea.groups) == normalizedGroupsForBackupComparison(eb.groups) &&
               ea.settings == eb.settings &&
               ea.shortcuts == eb.shortcuts
    }

    /// Runtime-only fields are preserved in backup payloads, but ignored for
    /// backup dedupe so app switching activity does not create backup churn.
    private func normalizedGroupsForBackupComparison(_ groups: [AppGroup]) -> [AppGroup] {
        groups.map { group in
            var normalized = group
            normalized.lastActiveAppBundleId = nil
            normalized.mruOrder = nil
            return normalized
        }
    }

    // MARK: - Export/Import
    
    /// Export all settings as JSON data
    public func exportData() throws -> Data {
        guard !needsGroupRecovery else { throw CocoaError(.fileReadCorruptFile) }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

        let exportPayload = SettingsExport.fullSnapshot(groups: groups)
        return try encoder.encode(exportPayload)
    }

    /// Import settings from exported JSON data
    public func importData(
        _ data: Data,
        validatingShortcutsWith validator: (
            KeyboardShortcuts.Shortcut,
            ShortcutAssignmentOwner
        ) -> ShortcutAssignmentRejection?
    ) throws -> SettingsImportResult {
        switch SettingsExport.validate(data: data) {
        case .success(let importPayload):
            return applyImport(importPayload, validatingShortcutsWith: validator)
        case .failure(let error):
            throw error
        }
    }

    /// Apply a decoded settings export directly
    public func applyImport(
        _ payload: SettingsExport,
        validatingShortcutsWith validator: (
            KeyboardShortcuts.Shortcut,
            ShortcutAssignmentOwner
        ) -> ShortcutAssignmentRejection?
    ) -> SettingsImportResult {
        guard payload.version == SettingsExport.currentVersion else {
            return .invalidVersion
        }

        let isRecovering = needsGroupRecovery
        if isRecovering {
            do {
                try preserveUnreadableGroups()
            } catch {
                return .recoveryPreservationFailed(error.localizedDescription)
            }
        }

        // Shortcut validation is a full preflight: `applyShortcuts` does not
        // persist any assignment unless every imported shortcut is accepted.
        if let rejection = payload.applyShortcuts(validatingWith: validator) {
            return .rejected(rejection)
        }

        needsGroupRecovery = false
        self.groups = payload.groups
        self.selectedGroupId = groups.first?.id
        payload.settings?.apply()
        saveGroups()
        if isRecovering { flushPendingSave() }

        // Re-register shortcuts for new groups
        NotificationCenter.default.post(name: .shortcutsNeedUpdate, object: nil)
        return .applied
    }
    
    // MARK: - Group Actions
    
    public func toggleGroupEnabled(_ group: AppGroup) {
        if let index = groups.firstIndex(where: { $0.id == group.id }) {
            groups[index].isEnabled.toggle()
            // Release the key immediately, before the asynchronous registration refresh.
            if !groups[index].isEnabled {
                KeyboardShortcuts.disable(group.shortcutName)
            }
            saveGroups()
            NotificationCenter.default.post(name: .shortcutsNeedUpdate, object: nil)
        }
    }
    
    public func renameGroup(_ group: AppGroup, newName: String) {
        if let index = groups.firstIndex(where: { $0.id == group.id }) {
            groups[index].name = newName
            groups[index].lastModified = Date()
            saveGroups()
        }
    }
    
}
