import SwiftUI
#if canImport(ShortcutCycleCore)
import ShortcutCycleCore
#endif


// MARK: - Focused Value Keys

struct SelectedTabKey: FocusedValueKey {
    typealias Value = Binding<String>
}

extension FocusedValues {
    var selectedTab: Binding<String>? {
        get { self[SelectedTabKey.self] }
        set { self[SelectedTabKey.self] = newValue }
    }
}

extension Notification.Name {
    static let deleteGroupRequested = Notification.Name("deleteGroupRequested")
    static let settingsTabRequested = Notification.Name("settingsTabRequested")
    static let backupBrowserRequested = Notification.Name("backupBrowserRequested")
}

@MainActor
enum SettingsWindowBridge {
    private static var openWindowAction: OpenWindowAction?

    static func register(openWindow: OpenWindowAction) {
        openWindowAction = openWindow
    }

    static func openSettingsWindow() -> Bool {
        guard let openWindowAction else { return false }
        openWindowAction(id: "settings")
        return true
    }
}


// MARK: - App Commands

struct AppCommands: Commands {
    @FocusedBinding(\.selectedTab) private var selectedTab
    @Environment(\.openWindow) private var openWindow
    @AppStorage("appTheme") private var appTheme: AppTheme = .system

    private var groupsDisabled: Bool {
        selectedTab != "groups" || GroupStore.shared.groups.count < 2
    }

    private var selectedGroupIndex: Int? {
        guard let currentId = GroupStore.shared.selectedGroupId else { return nil }
        return GroupStore.shared.groups.firstIndex(where: { $0.id == currentId })
    }

    private var canMoveGroupUp: Bool {
        selectedTab == "groups" && (selectedGroupIndex ?? 0) > 0
    }

    private var canMoveGroupDown: Bool {
        guard let selectedGroupIndex else { return false }
        return selectedTab == "groups" && selectedGroupIndex < GroupStore.shared.groups.count - 1
    }

    var body: some Commands {
        // Keep a non-lazy reference to openWindow for URL/shortcut cold-start requests.
        let _ = SettingsWindowBridge.register(openWindow: openWindow)

        CommandGroup(replacing: .appSettings) {
            Button("Settings...") {
                ShortcutCycleURLRouter.openSettingsFromOutsideView(tab: .general)
            }
            .keyboardShortcut(",", modifiers: .command)
        }

        CommandGroup(replacing: .newItem) {
            Button("Add Group") {
                selectedTab = "groups"
                GroupStore.shared.columnVisibility = .all
                GroupStore.shared.isAddingGroup = true
            }
            .keyboardShortcut("n", modifiers: .command)
            .disabled(selectedTab == nil || GroupStore.shared.needsGroupRecovery)

            Button("Delete Group") {
                NotificationCenter.default.post(name: .deleteGroupRequested, object: nil)
            }
            .keyboardShortcut(.delete, modifiers: .command)
            .disabled(selectedTab != "groups" || GroupStore.shared.selectedGroupId == nil)
        }

        CommandMenu("View") {
            Button("Toggle Sidebar") {
                let store = GroupStore.shared
                store.columnVisibility = store.columnVisibility == .detailOnly ? .all : .detailOnly
            }
            .keyboardShortcut("s", modifiers: [.command, .control])
            .disabled(selectedTab != "groups")

            Button("Toggle Appearance") {
                appTheme = appTheme.toggledAppearance(
                    using: NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua])
                )
                GroupStore.shared.configurationDidChange()
            }
            .keyboardShortcut("a", modifiers: [.command, .control])

            Divider()

            Button("Groups") {
                selectedTab = "groups"
            }
            .keyboardShortcut("1", modifiers: .command)
            .disabled(selectedTab == nil)

            Button("General") {
                selectedTab = "general"
            }
            .keyboardShortcut("2", modifiers: .command)
            .disabled(selectedTab == nil)

            Divider()

            // Primary: arrow keys
            Button("Previous Group") {
                selectPreviousGroup()
            }
            .keyboardShortcut(.upArrow, modifiers: .command)
            .disabled(groupsDisabled)

            Button("Next Group") {
                selectNextGroup()
            }
            .keyboardShortcut(.downArrow, modifiers: .command)
            .disabled(groupsDisabled)

            Divider()

            // Alternative: brackets
            Button("Previous Group") {
                selectPreviousGroup()
            }
            .keyboardShortcut("[", modifiers: .command)
            .disabled(groupsDisabled)

            Button("Next Group") {
                selectNextGroup()
            }
            .keyboardShortcut("]", modifiers: .command)
            .disabled(groupsDisabled)

            // Alternative: vim-style
            Button("Previous Group") {
                selectPreviousGroup()
            }
            .keyboardShortcut("k", modifiers: .command)
            .disabled(groupsDisabled)

            Button("Next Group") {
                selectNextGroup()
            }
            .keyboardShortcut("j", modifiers: .command)
            .disabled(groupsDisabled)

            Divider()

            Button("Move Group Up") {
                moveSelectedGroup(by: -1)
            }
            .keyboardShortcut(.upArrow, modifiers: [.command, .option])
            .disabled(!canMoveGroupUp)

            Button("Move Group Down") {
                moveSelectedGroup(by: 1)
            }
            .keyboardShortcut(.downArrow, modifiers: [.command, .option])
            .disabled(!canMoveGroupDown)
        }
    }

    private func selectPreviousGroup() {
        let store = GroupStore.shared
        guard store.groups.count >= 2 else { return }
        guard let currentId = store.selectedGroupId,
              let currentIndex = store.groups.firstIndex(where: { $0.id == currentId }) else {
            if let firstGroup = store.groups.first {
                GroupSwitchPerformanceTracker.shared.beginGroupSwitch(
                    to: firstGroup.id,
                    source: "command-previous",
                    expectedGroupIconCount: firstGroup.apps.count
                )
                store.selectedGroupId = firstGroup.id
            }
            return
        }
        let previousIndex = currentIndex == 0 ? store.groups.count - 1 : currentIndex - 1
        let previousGroup = store.groups[previousIndex]
        GroupSwitchPerformanceTracker.shared.beginGroupSwitch(
            to: previousGroup.id,
            source: "command-previous",
            expectedGroupIconCount: previousGroup.apps.count
        )
        store.selectedGroupId = previousGroup.id
    }

    private func selectNextGroup() {
        let store = GroupStore.shared
        guard store.groups.count >= 2 else { return }
        guard let currentId = store.selectedGroupId,
              let currentIndex = store.groups.firstIndex(where: { $0.id == currentId }) else {
            if let firstGroup = store.groups.first {
                GroupSwitchPerformanceTracker.shared.beginGroupSwitch(
                    to: firstGroup.id,
                    source: "command-next",
                    expectedGroupIconCount: firstGroup.apps.count
                )
                store.selectedGroupId = firstGroup.id
            }
            return
        }
        let nextIndex = currentIndex == store.groups.count - 1 ? 0 : currentIndex + 1
        let nextGroup = store.groups[nextIndex]
        GroupSwitchPerformanceTracker.shared.beginGroupSwitch(
            to: nextGroup.id,
            source: "command-next",
            expectedGroupIconCount: nextGroup.apps.count
        )
        store.selectedGroupId = nextGroup.id
    }

    private func moveSelectedGroup(by delta: Int) {
        let store = GroupStore.shared
        guard let currentId = store.selectedGroupId,
              let currentIndex = store.groups.firstIndex(where: { $0.id == currentId }) else {
            return
        }

        let targetIndex = currentIndex + delta
        guard store.groups.indices.contains(targetIndex) else { return }

        let destination = delta > 0 ? targetIndex + 1 : targetIndex
        store.moveGroups(from: IndexSet(integer: currentIndex), to: destination)
        store.selectedGroupId = currentId
    }
}


// MARK: - Settings Window Observer

/// Observes the settings window so focus-related affordances can react to key navigation.
struct SettingsWindowObserver: NSViewRepresentable {
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = ObserverView()
        view.onWindowReady = { window in
            context.coordinator.observe(window: window)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    final class ObserverView: NSView {
        var onWindowReady: ((NSWindow) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            onWindowReady?(window)
        }
    }

    final class Coordinator {
        private var keyEventMonitor: Any?
        private weak var observedWindow: NSWindow?

        func observe(window: NSWindow) {
            guard observedWindow !== window else { return }
            removeObservers()
            observedWindow = window

            window.identifier = NSUserInterfaceItemIdentifier("settings")

            keyEventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                self?.handleKeyDown(event)
                return event
            }
        }

        func handleKeyDown(_ event: NSEvent) {
            guard shouldRevealFocus(for: event, in: observedWindow) else { return }
            scheduleFocusReveal()
        }

        func shouldRevealFocus(for event: NSEvent, in window: NSWindow?) -> Bool {
            guard let observedWindow, observedWindow === window else {
                return false
            }

            let isObservedWindowEvent = event.window === observedWindow || event.windowNumber == observedWindow.windowNumber
            guard isObservedWindowEvent else { return false }

            return event.keyCode == 48
        }

        func scheduleFocusReveal() {
            DispatchQueue.main.async { [weak self] in
                self?.revealFocusedControl()
                DispatchQueue.main.async { [weak self] in
                    self?.revealFocusedControl()
                }
            }
        }

        func revealFocusedControl() {
            guard let observedWindow,
                  let focusedView = focusedView(in: observedWindow) else {
                return
            }

            focusedView.scrollToVisible(focusedView.bounds.insetBy(dx: 0, dy: -20))
        }

        func focusedView(in window: NSWindow) -> NSView? {
            if let textView = window.firstResponder as? NSTextView {
                if let delegateView = textView.delegate as? NSView {
                    return delegateView
                }

                return textView
            }

            return window.firstResponder as? NSView
        }

        private func removeObservers() {
            if let keyEventMonitor {
                NSEvent.removeMonitor(keyEventMonitor)
                self.keyEventMonitor = nil
            }
        }

        deinit {
            removeObservers()
        }
    }
}

// MARK: - Custom URL Scheme

// MARK: - URL Navigation State

@MainActor
enum ShortcutCycleURLNavigationState {
    private static var pendingSettingsTab: URLSettingsTab?
    private static var pendingOpenBackupBrowser = false

    static func request(tab: URLSettingsTab?) {
        if let tab {
            pendingSettingsTab = tab
        }
    }

    static func requestBackupBrowser() {
        pendingSettingsTab = .general
        pendingOpenBackupBrowser = true
    }

    static func consumePendingSettingsTab() -> URLSettingsTab? {
        defer { pendingSettingsTab = nil }
        return pendingSettingsTab
    }

    static func consumePendingBackupBrowser() -> Bool {
        defer { pendingOpenBackupBrowser = false }
        return pendingOpenBackupBrowser
    }

    static func markSettingsTabHandled(_ tab: URLSettingsTab) {
        if pendingSettingsTab == tab {
            pendingSettingsTab = nil
        }
    }

    static func markBackupBrowserHandled() {
        pendingOpenBackupBrowser = false
    }
}

// MARK: - URL Router

@MainActor
enum ShortcutCycleURLRouter {
    static func openSettingsFromOutsideView(tab: URLSettingsTab? = nil) {
        openSettingsWindow(tab: tab)
    }

    static func handle(_ url: URL, store suppliedStore: GroupStore? = nil) {
        guard let command = ShortcutCycleURLParser.parse(url) else { return }

        let store = suppliedStore ?? GroupStore.shared

        if store.needsGroupRecovery {
            switch command {
            case .createGroup, .deleteGroup, .renameGroup, .reorderGroup, .addApp, .removeApp,
                 .enableGroup, .disableGroup, .toggleGroup, .backup:
                openSettingsWindow(tab: .groups)
                return
            default:
                break
            }
        }

        switch command {
        case .openSettings(let tab):
            openSettingsWindow(tab: tab)
        case .openBackupBrowser:
            openBackupBrowser()
        case .cycle(let target):
            guard let group = URLRouterLogic.resolveGroup(target, groups: store.groups, selectedGroup: store.selectedGroup),
                  group.isEnabled else {
                return
            }
            store.selectedGroupId = group.id
            AppSwitcher.shared.handleShortcut(for: group, store: store)
        case .selectGroup(let target):
            guard let group = URLRouterLogic.resolveGroup(target, groups: store.groups, selectedGroup: store.selectedGroup) else { return }
            store.selectedGroupId = group.id
        case .enableGroup(let target):
            setGroupEnabledState(true, for: target, store: store)
        case .disableGroup(let target):
            setGroupEnabledState(false, for: target, store: store)
        case .toggleGroup(let target):
            guard let group = URLRouterLogic.resolveGroup(target, groups: store.groups, selectedGroup: store.selectedGroup) else { return }
            store.toggleGroupEnabled(group)
        case .backup:
            _ = store.manualBackup()
        case .flushAutoSave:
            store.flushPendingSave()
            store.flushPendingBackup()
        case .setSetting(let key, let value):
            applySetting(key: key, value: value, store: store)
        case .exportSettings(let path):
            exportSettings(to: path, store: store)
        case .importSettings(let path):
            importSettings(from: path, store: store)
        case .restoreBackup(let target):
            restoreBackup(target: target, store: store)
        case .createGroup(let name):
            _ = store.addGroup(name: name)
            NotificationCenter.default.post(name: .shortcutsNeedUpdate, object: nil)
        case .deleteGroup(let target):
            guard let group = URLRouterLogic.resolveGroup(target, groups: store.groups, selectedGroup: store.selectedGroup) else { return }
            let alert = NSAlert()
            alert.messageText = "Delete '\(group.name)'?"
            alert.informativeText = "This will permanently remove the group and its shortcut."
            alert.alertStyle = .warning
            alert.addButton(withTitle: "Delete")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            store.deleteGroup(group)
        case .renameGroup(let target, let newName):
            guard let group = URLRouterLogic.resolveGroup(target, groups: store.groups, selectedGroup: store.selectedGroup) else { return }
            store.renameGroup(group, newName: newName)
        case .reorderGroup(let target, let position):
            guard let group = URLRouterLogic.resolveGroup(target, groups: store.groups, selectedGroup: store.selectedGroup) else { return }
            guard let currentIndex = store.groups.firstIndex(where: { $0.id == group.id }) else { return }
            let clampedDestination = min(max(position - 1, 0), store.groups.count - 1)
            let toOffset = clampedDestination > currentIndex ? clampedDestination + 1 : clampedDestination
            store.moveGroups(from: IndexSet(integer: currentIndex), to: toOffset)
        case .addApp(let target, let bundleId):
            guard let group = URLRouterLogic.resolveGroup(target, groups: store.groups, selectedGroup: store.selectedGroup) else { return }
            guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId),
                  let appItem = AppItem.from(appURL: appURL) else {
                return
            }
            store.addApp(appItem, to: group.id)
        case .removeApp(let target, let bundleId):
            guard let group = URLRouterLogic.resolveGroup(target, groups: store.groups, selectedGroup: store.selectedGroup) else { return }
            guard let appItem = group.apps.first(where: { $0.bundleIdentifier == bundleId }) else { return }
            store.removeApp(appItem, from: group.id)
        case .listGroups:
            let groupsData = store.groups.enumerated().map { index, group in
                [
                    "id": group.id.uuidString,
                    "name": group.name,
                    "isEnabled": group.isEnabled,
                    "appCount": group.apps.count,
                    "index": index + 1
                ] as [String: Any]
            }
            writeQueryResult(groupsData, command: "list-groups")
        case .getGroup(let target):
            guard let group = URLRouterLogic.resolveGroup(target, groups: store.groups, selectedGroup: store.selectedGroup) else {
                writeQueryFailure("Group not found", command: "get-group")
                return
            }
            let appsData = group.apps.map { app in
                [
                    "bundleId": app.bundleIdentifier,
                    "name": app.name
                ]
            }
            let groupData: [String: Any] = [
                "id": group.id.uuidString,
                "name": group.name,
                "isEnabled": group.isEnabled,
                "apps": appsData
            ]
            writeQueryResult(groupData, command: "get-group")
        }
    }

    private static func openSettingsWindow(tab: URLSettingsTab?) {
        if let tab {
            ShortcutCycleURLNavigationState.request(tab: tab)
        }

        if let settingsWindow = NSApp.windows.first(where: { window in
            window.identifier?.rawValue == "settings"
        }) {
            if !settingsWindow.isVisible {
                NSApp.unhide(nil)
                settingsWindow.orderFrontRegardless()
            }
            settingsWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            if let tab {
                NotificationCenter.default.post(
                    name: .settingsTabRequested,
                    object: tab.rawValue
                )
            }
            return
        }

        requestSettingsWindowOpen()
    }

    private static func openBackupBrowser() {
        ShortcutCycleURLNavigationState.requestBackupBrowser()

        let windowAlreadyOpen = NSApp.windows.contains(where: { window in
            window.identifier?.rawValue == "settings"
        })

        openSettingsWindow(tab: .general)

        if windowAlreadyOpen {
            NotificationCenter.default.post(name: .backupBrowserRequested, object: nil)
        }
    }

    private static func requestSettingsWindowOpen() {
        NSApp.activate(ignoringOtherApps: true)

        if SettingsWindowBridge.openSettingsWindow() {
            return
        }

        let showSettingsSelector = Selector(("showSettingsWindow:"))
        if NSApp.sendAction(showSettingsSelector, to: nil, from: nil) {
            return
        }

        // The app can still be wiring up scenes at launch time. Retry briefly.
        let retryDelays: [TimeInterval] = [0.10, 0.20, 0.40]
        for (index, delay) in retryDelays.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                guard !NSApp.windows.contains(where: { $0.identifier?.rawValue == "settings" }) else { return }

                if SettingsWindowBridge.openSettingsWindow() {
                    return
                }
                _ = NSApp.sendAction(showSettingsSelector, to: nil, from: nil)

                // Keep app visible while retries are in progress.
                if index == retryDelays.count - 1 {
                    NSApp.activate(ignoringOtherApps: true)
                }
            }
        }
    }

    private static func setGroupEnabledState(_ isEnabled: Bool, for target: URLGroupTarget, store: GroupStore) {
        guard var group = URLRouterLogic.resolveGroup(target, groups: store.groups, selectedGroup: store.selectedGroup) else { return }
        guard group.isEnabled != isEnabled else { return }

        group.isEnabled = isEnabled
        store.updateGroup(group)
        NotificationCenter.default.post(name: .shortcutsNeedUpdate, object: nil)
    }

    static func applySetting(key: String, value: String, store: GroupStore) {
        let previous = AppSettings.current()
        switch key {
        case "showhud", "hud":
            guard let boolValue = URLRouterLogic.parseBool(value) else { return }
            UserDefaults.standard.set(boolValue, forKey: "showHUD")
        case "showshortcutinhud", "hudshortcut", "showshortcut":
            guard let boolValue = URLRouterLogic.parseBool(value) else { return }
            UserDefaults.standard.set(boolValue, forKey: "showShortcutInHUD")
        case "apptheme", "theme", "appearance":
            guard let themeRawValue = URLRouterLogic.parseTheme(value),
                  let theme = AppTheme(rawValue: themeRawValue) else { return }
            UserDefaults.standard.set(theme.rawValue, forKey: "appTheme")
        case "selectedlanguage", "language":
            let supportedCodes = LanguageManager.shared.supportedLanguages.map(\.code)
            guard let language = URLRouterLogic.parseLanguage(value, supportedCodes: supportedCodes) else { return }
            UserDefaults.standard.set(language, forKey: "selectedLanguage")
            LanguageManager.shared.syncAppleLanguages(for: language)
        case "openatlogin", "launchatlogin":
            guard let boolValue = URLRouterLogic.parseBool(value) else { return }
            LaunchAtLoginManager.shared.setEnabled(boolValue)
            return
        default:
            return
        }
        if AppSettings.current() != previous { store.configurationDidChange() }
    }

    private static func exportSettings(to rawPath: String?, store: GroupStore) {
        let destinationURL: URL
        if let rawPath {
            switch URLCommandFileValidation.validateImportURL(rawPath: rawPath, home: sandboxHomeURL()) {
            case .success(let explicitURL):
                destinationURL = explicitURL
            case .failure(let error):
                presentURLCommandError(URLRouterLogic.exportPathErrorMessage(for: error, home: NSHomeDirectory()))
                return
            }
        } else {
            destinationURL = defaultExportSettingsFileURL()
        }

        let shouldPromptForOverwrite = rawPath != nil
        if shouldPromptForOverwrite && FileManager.default.fileExists(atPath: destinationURL.path) {
            let alert = NSAlert()
            alert.messageText = "Overwrite Existing File?"
            alert.informativeText = "A file already exists at \(destinationURL.path). Do you want to replace it?"
            alert.alertStyle = .warning
            alert.addButton(withTitle: "Overwrite")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }

        do {
            let data = try store.exportData()
            let parentDirectory = destinationURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: parentDirectory, withIntermediateDirectories: true)
            try data.write(to: destinationURL, options: .atomic)
        } catch {
            presentURLCommandError("Failed to export settings to \(destinationURL.path): \(error.localizedDescription)")
        }
    }

    private static func importSettings(from rawPath: String, store: GroupStore) {
        let language = UserDefaults.standard.string(forKey: "selectedLanguage") ?? "system"
        let fileURL: URL
        switch URLCommandFileValidation.validateImportURL(rawPath: rawPath, home: sandboxHomeURL()) {
        case .success(let validatedURL):
            fileURL = validatedURL
        case .failure(let error):
            presentURLCommandError(URLRouterLogic.importPathErrorMessage(for: error, home: NSHomeDirectory()))
            return
        }

        let alert = NSAlert()
        alert.messageText = "Import Settings?"
        alert.informativeText = "This will replace all current groups and settings with the contents of \(fileURL.lastPathComponent)."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Import")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        do {
            let data = try Data(contentsOf: fileURL)
            switch try store.importData(
                data,
                validatingShortcutsWith: ShortcutReservationValidator.makeImportValidator()
            ) {
            case .applied:
                break
            case .rejected(let rejection):
                presentURLCommandError(rejection.message { $0.localized(language: language) })
            case .recoveryPreservationFailed(let reason):
                presentURLCommandError(reason)
            case .invalidVersion:
                presentURLCommandError(SettingsExportError.invalidVersion.localizedDescription)
            }
        } catch {
            let reason = SettingsExportError.message(for: error, language: language)
            presentURLCommandError(String(format: "Failed to import settings from %@: %@".localized(language: language), fileURL.path, reason))
        }
    }

    static func restoreConfirmation(filename: String, language: String) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Restore Backup?".localized(language: language)
        let source = String(format: "Restore from %@?".localized(language: language), filename)
        let explanation = "This will replace all current groups and settings with the selected backup. This action cannot be undone.".localized(language: language)
        alert.informativeText = source + "\n\n" + explanation
        alert.addButton(withTitle: "Restore".localized(language: language))
        alert.addButton(withTitle: "Cancel".localized(language: language))
        return alert
    }

    private static func restoreBackup(target: URLBackupTarget?, store: GroupStore) {
        let backupURL: URL
        switch URLCommandFileValidation.resolveBackupURL(
            target: target,
            backupDirectory: store.backupDirectory,
            home: sandboxHomeURL()
        ) {
        case .success(let resolvedURL):
            backupURL = resolvedURL
        case .failure(let error):
            presentURLCommandError(URLRouterLogic.backupTargetErrorMessage(for: error, home: NSHomeDirectory()))
            return
        }

        let language = UserDefaults.standard.string(forKey: "selectedLanguage") ?? "system"
        let alert = restoreConfirmation(filename: backupURL.lastPathComponent, language: language)
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let data: Data
        do {
            data = try Data(contentsOf: backupURL)
        } catch {
            presentURLCommandError("Failed to read backup file at \(backupURL.path): \(error.localizedDescription)")
            return
        }

        switch SettingsExport.validate(data: data) {
        case .success(let export):
            switch store.applyImport(
                export,
                validatingShortcutsWith: ShortcutReservationValidator.makeImportValidator()
            ) {
            case .applied:
                break
            case .rejected(let rejection):
                let language = UserDefaults.standard.string(forKey: "selectedLanguage") ?? "system"
                presentURLCommandError(rejection.message { $0.localized(language: language) })
            case .recoveryPreservationFailed(let reason):
                presentURLCommandError(reason)
            case .invalidVersion:
                presentURLCommandError(SettingsExportError.invalidVersion.localizedDescription)
            }
        case .failure(let error):
            let reason = SettingsExportError.message(for: error, language: language)
            presentURLCommandError(String(format: "Failed to restore backup from %@: %@".localized(language: language), backupURL.path, reason))
        }
    }

    private static func writeQueryResult(_ data: Any, command: String) {
        let result: [String: Any] = [
            "command": command,
            "success": true,
            "data": data
        ]
        writeQueryPayload(result)
    }

    private static func writeQueryFailure(_ message: String, command: String) {
        let result: [String: Any] = [
            "command": command,
            "success": false,
            "error": message
        ]
        writeQueryPayload(result)
    }

    private static func writeQueryPayload(_ payload: [String: Any]) {
        let jsonData: Data
        do {
            jsonData = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
        } catch {
            print("URL command failed to serialize query payload: \(error.localizedDescription)")
            return
        }

        let url = queryResultFileURL()
        let parentDir = url.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)
            try jsonData.write(to: url, options: .atomic)
        } catch {
            print("URL command failed to write query payload to \(url.path): \(error.localizedDescription)")
        }
    }

    private static func queryResultFileURL() -> URL {
        // In sandboxed builds, NSHomeDirectory() is the app container's Data directory.
        // Writing under <home>/tmp keeps the output deterministic and writable.
        return sandboxHomeURL()
            .appendingPathComponent("tmp", isDirectory: true)
            .appendingPathComponent(ShortcutCycleURLParser.queryResultFileName, isDirectory: false)
    }

    private static func defaultExportSettingsFileURL() -> URL {
        return sandboxHomeURL()
            .appendingPathComponent("tmp", isDirectory: true)
            .appendingPathComponent("ShortcutCycle-Settings.json", isDirectory: false)
    }

    private static func sandboxHomeURL() -> URL {
        URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
    }

    private static func presentURLCommandError(_ message: String) {
        print("URL command failed: \(message)")

        let alert = NSAlert()
        let language = UserDefaults.standard.string(forKey: "selectedLanguage") ?? "system"
        alert.messageText = "URL Command Failed".localized(language: language)
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK".localized(language: language))
        _ = alert.runModal()
    }

}


@main
struct ShortcutCycleApp: App {
    @StateObject private var store: GroupStore
    @AppStorage("selectedLanguage") private var selectedLanguage = "system"
    @StateObject private var localeObserver = LocaleObserver()

    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    init() {
        #if DEBUG
        if let screenshotArguments = ScreenshotArguments.current {
            ScreenshotRuntime.primeDefaults(for: screenshotArguments)
            LaunchAtLoginManager.setScreenshotOverride(isEnabled: true)

            let screenshotStore = ScreenshotRuntime.makeStore()
            ScreenshotRuntime.seed(store: screenshotStore, for: screenshotArguments)
            ScreenshotWindowLifecycle.configure(store: screenshotStore)
            _store = StateObject(wrappedValue: screenshotStore)
        } else {
            WelcomeExperiencePolicy.isScreenshotModeEnabled = false
            LaunchAtLoginManager.setScreenshotOverride(isEnabled: nil)
            RunningAppQuickAddCatalog.shared.setOverrideApps(nil)
            _store = StateObject(wrappedValue: GroupStore.shared)

            // Accessibility-audit mode keeps Settings open so Accessibility
            // Inspector can attach to it. Do not let that temporary harness
            // intercept the user's real global shortcuts.
            if !AccessibilityAuditMode.isActive {
                Task { @MainActor in
                    ShortcutManager.shared.registerAllShortcuts()
                }
            }
        }
        #else
        _store = StateObject(wrappedValue: GroupStore.shared)

        Task { @MainActor in
            ShortcutManager.shared.registerAllShortcuts()
        }
        #endif

        // Sync AppleLanguages so third-party bundles (e.g. KeyboardShortcuts) use the
        // correct locale. Must run before any view creates a KeyboardShortcuts.Recorder.
        let selected = UserDefaults.standard.string(forKey: "selectedLanguage") ?? "system"
        LanguageManager.shared.syncAppleLanguages(for: selected)
    }

    var body: some Scene {
        #if DEBUG
        let isScreenshotMode = ScreenshotArguments.current != nil
        #else
        let isScreenshotMode = false
        #endif

        // Menu bar extra
        MenuBarExtra(
            "Shortcut Cycle",
            systemImage: "command.square.fill",
            isInserted: .constant(!isScreenshotMode)
        ) {
            MenuBarView(selectedLanguage: selectedLanguage)
                .environmentObject(store)
                .id("\(selectedLanguage)-\(localeObserver.id)") // Force redraw on language or system locale change
        }
        .menuBarExtraStyle(.window)

        // Settings window
        Window("Shortcut Cycle", id: "settings") {
            MainView()
                .environmentObject(store)
                .environmentObject(localeObserver)
        }
        .defaultSize(width: 700, height: 500)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            AppCommands()
        }
    }


}


@MainActor
class AppDelegate: NSObject, NSApplicationDelegate {
    private var hasEvaluatedInitialManualActivation = false
    private var suppressAutomaticWelcomeForCurrentLaunch = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Run as a menu bar app (no Dock icon or Command-Tab entry).
        NSApp.setActivationPolicy(.accessory)

        // Register for URL events directly via Apple Events.
        // This is more reliable than application(_:open:) or .onOpenURL,
        // which can fail when a SwiftUI Window is already the key window.
        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(handleURLEvent(_:withReply:)),
            forEventClass: AEEventClass(kInternetEventClass),
            andEventID: AEEventID(kAEGetURL)
        )
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        #if DEBUG
        guard ScreenshotArguments.current == nil, !AccessibilityAuditMode.isActive else { return }
        #endif
        guard !hasEvaluatedInitialManualActivation else { return }
        hasEvaluatedInitialManualActivation = true

        if WelcomeExperiencePolicy.prepareAutomaticSettingsOpenIfNeeded(
            suppressForCurrentLaunch: suppressAutomaticWelcomeForCurrentLaunch
        ) {
            ShortcutCycleURLRouter.openSettingsFromOutsideView(tab: .groups)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if AccessibilityAuditMode.isActive {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                ShortcutCycleURLRouter.openSettingsFromOutsideView(tab: .groups)
            }
            return
        }

        guard let screenshotArguments = ScreenshotArguments.current else { return }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            ScreenshotWindowLifecycle.present(arguments: screenshotArguments)
        }
        #endif
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        #if DEBUG
        guard ScreenshotArguments.current == nil else { return false }
        #endif
        guard !flag else { return false }
        ShortcutCycleURLRouter.openSettingsFromOutsideView()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    @objc private func handleURLEvent(
        _ event: NSAppleEventDescriptor,
        withReply reply: NSAppleEventDescriptor
    ) {
        #if DEBUG
        guard ScreenshotArguments.current == nil else { return }
        #endif
        // Apple Events are delivered before applicationDidBecomeActive on a URL-scheme
        // cold launch, so setting this flag here reliably prevents auto-open of Settings
        // when the launch was triggered externally (e.g. shortcutcycle:// URL).
        suppressAutomaticWelcomeForCurrentLaunch = true
        guard let urlString = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue,
              let url = URL(string: urlString) else {
            return
        }
        ShortcutCycleURLRouter.handle(url)
    }
}


// MARK: - Theme Manager

enum AppTheme: String, CaseIterable, Identifiable {
    case system
    case light
    case dark
    
    var id: String { rawValue }
    
    var displayName: String {
        switch self {
        case .system: return "System Default"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
    
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
    
    // For icon in menu
    var icon: String {
        switch self {
        case .system: return "display"
        case .light: return "sun.max.fill"
        case .dark: return "moon.fill"
        }
    }

    func toggledAppearance(using effectiveAppearanceName: NSAppearance.Name?) -> AppTheme {
        let isCurrentlyDark: Bool

        switch self {
        case .light:
            isCurrentlyDark = false
        case .dark:
            isCurrentlyDark = true
        case .system:
            isCurrentlyDark = effectiveAppearanceName == .darkAqua
        }

        return isCurrentlyDark ? .light : .dark
    }
}
