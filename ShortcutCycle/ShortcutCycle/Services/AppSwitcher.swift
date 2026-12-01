
import Foundation
import AppKit
import SwiftUI
import Carbon // For kVK constants if needed
import CoreGraphics // For CGEventSource
import KeyboardShortcuts
import Combine
#if canImport(ShortcutCycleCore)
import ShortcutCycleCore
#endif

// MARK: - AppSwitcher

/// Delayed recovery may only act on the most recent switch, including switches
/// that have been accepted but are still waiting for the modifier release.
@MainActor
final class AppSwitchIntent {
    private(set) static var current = AppSwitchIntent()

    @discardableResult
    static func begin() -> AppSwitchIntent {
        current = AppSwitchIntent()
        return current
    }

    var isCurrent: Bool { self === Self.current }

    typealias Scheduler = (@escaping @MainActor @Sendable () -> Void) -> Void

    nonisolated static func afterWindowCheckDelay(_ action: @escaping @MainActor @Sendable () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: action)
    }

    nonisolated static func afterActivationDelay(_ action: @escaping @MainActor @Sendable () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: action)
    }

    func restoreWindowsIfNeeded(
        scheduleCheck: Scheduler = afterWindowCheckDelay,
        scheduleReopen: @escaping Scheduler = afterActivationDelay,
        hasVisibleWindows: @escaping @MainActor () -> Bool,
        reactivate: @escaping @MainActor () -> Void,
        reopen: @escaping @MainActor () -> Void
    ) {
        scheduleCheck {
            guard self.isCurrent, !hasVisibleWindows() else { return }
            reactivate()
            scheduleReopen {
                guard self.isCurrent else { return }
                reopen()
            }
        }
    }
}

enum OnScreenWindows {
    private static func snapshot() -> [[String: Any]]? {
        CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
    }

    static func owners() -> Set<pid_t>? {
        guard let windows = snapshot() else { return nil }
        return Set(windows.compactMap { $0[kCGWindowOwnerPID as String] as? pid_t })
    }

    static func hasWindows(for pid: pid_t) -> Bool {
        snapshot()?.contains { $0[kCGWindowOwnerPID as String] as? pid_t == pid } ?? true
    }
}

/// Handles the core app switching logic for groups
@MainActor
class AppSwitcher: @preconcurrency ObservableObject {
    static let shared = AppSwitcher()
    
    let objectWillChange = ObservableObjectPublisher()
    var unhideRunningApp: (NSRunningApplication) -> Void = { app in
        app.unhide()
    }
    var activateRunningAppInstance: (NSRunningApplication) -> Bool = { app in
        if NSApp?.isActive == true {
            NSApp?.yieldActivation(to: app)
            return app.activate(from: .current, options: .activateAllWindows)
        }
        return app.activate(options: .activateAllWindows)
    }
    var isRunningAppActive: (NSRunningApplication) -> Bool = { app in
        app.isActive
    }
    var hideRunningApp: (NSRunningApplication) -> Void = { app in
        app.hide()
    }
    private var lastInvokedGroupId: UUID?
    private var cycleSessionState: CycleSessionState?
    private let cycleSessionTimeout: TimeInterval = 1.2
    
    private init() {
        UserDefaults.standard.register(defaults: ["showHUD": true, "showShortcutInHUD": true])
    }
    
    /// Handle a shortcut activation for a given group
    func handleShortcut(for group: AppGroup, store: GroupStore, frontmostAppIdAtKeyDown: String? = nil) {
        guard !group.apps.isEmpty else { return }

        cycle(in: group, items: getHUDItems(for: group), store: store, frontmostAppId: frontmostAppIdAtKeyDown)
    }

    func handleShortcutRelease(for groupId: UUID) {
        HUDManager.shared.handleShortcutKeyUp(for: groupId)
    }

    /// Resolves a switch against one snapshot of the group's available apps.
    func cycle(in group: AppGroup, items: [HUDAppItem], store: GroupStore, frontmostAppId: String?) {
        let hud = HUDManager.shared
        let showHUD = UserDefaults.standard.bool(forKey: "showHUD")
        let prioritizeFrontmost = lastInvokedGroupId == nil || lastInvokedGroupId == group.id

        guard let firstApp = group.apps.first else { return }
        hud.cancelSessionIfNeeded(for: group.id, showHUD: showHUD)
        guard !hud.isLooping else { return }
        AppSwitchIntent.begin()
        if lastInvokedGroupId != group.id {
            cycleSessionState = nil
        }
        lastInvokedGroupId = group.id

        if !items.contains(where: \.isRunning) {
            hud.cancelSession()
            // In open-if-needed mode, MRU may put another app first.
            let item = items.first ?? HUDAppItem(bundleId: firstApp.bundleIdentifier, name: firstApp.name, icon: getIcon(for: firstApp))
            if !showHUD && group.shouldOpenAppIfNeeded {
                cycleSessionState = CycleSessionState(
                    groupId: group.id, cycleOrder: items.map(\.id),
                    lastSelectedId: item.id, updatedAt: Date()
                )
            } else {
                cycleSessionState = nil
            }
            if group.shouldOpenAppIfNeeded {
                activateOrLaunch(bundleId: item.bundleId, pid: item.pid)
            } else {
                launchApp(bundleIdentifier: item.bundleId)
            }
            store.updateLastActiveApp(bundleId: item.id, for: group.id)
            store.updateMRUOrder(activatedId: item.id, activatedBundleId: item.bundleId, for: group.id, liveItemIds: Set(items.map(\.id)))
            LaunchOverlayManager.shared.show(appName: item.name, appIcon: item.icon)
            return
        }

        let isRunningOnlyToggle = !group.shouldOpenAppIfNeeded && items.count == 1
        if isRunningOnlyToggle, let item = items.first {
            cycleSessionState = nil
            let apps = NSRunningApplication.runningApplications(withBundleIdentifier: item.bundleId)
            if let app = apps.first(where: { item.pid == nil || $0.processIdentifier == item.pid }), isRunningAppActive(app) {
                hud.cancelSession()
                hideRunningApp(app)
                store.updateMRUOrder(activatedId: item.id, activatedBundleId: item.bundleId, for: group.id, liveItemIds: [item.id])
                return
            }
        }

        let ids = items.map(\.id)
        let lastActiveId = AppCyclingLogic.resolveLastActiveId(
            storedId: group.lastActiveAppBundleId,
            items: items.map { ResolvableAppItem(id: $0.id, bundleId: $0.bundleId) }
        )
        let nextId = AppCyclingLogic.nextAppId(
            items: ids.map { CyclingAppItem(id: $0) },
            currentFrontmostAppId: frontmostAppId ?? currentFrontmostApplicationId(),
            currentHUDSelectionId: hud.currentSelectedAppId,
            lastActiveAppId: lastActiveId,
            isHUDVisible: hud.isSessionActive,
            prioritizeFrontmost: prioritizeFrontmost
        )
        let selectedId = resolveSessionNextAppId(groupId: group.id, itemIds: ids, fallbackNextId: nextId, useSession: !showHUD && !isRunningOnlyToggle, isHUDVisible: hud.isSessionActive)
        let liveItemIds = Set(ids)
        let finalize: (String) -> Void = { [weak store] id in
            guard let item = items.first(where: { $0.id == id }), let store else { return }
            store.updateLastActiveApp(bundleId: item.id, for: group.id)
            store.updateMRUOrder(activatedId: item.id, activatedBundleId: item.bundleId, for: group.id, liveItemIds: liveItemIds)
        }

        if showHUD {
            let shortcut = KeyboardShortcuts.getShortcut(for: group.shortcutName)
            hud.scheduleShow(
                items: items, activeAppId: selectedId, groupId: group.id,
                modifierFlags: shortcut?.modifiers, shortcut: group.shortcutDisplayString,
                activeKey: shortcut?.key, onFinalize: finalize
            )
        } else if let item = items.first(where: { $0.id == selectedId }) {
            activateOrLaunch(bundleId: item.bundleId, pid: item.pid)
            finalize(item.id)
        }
    }

    // MARK: - Helpers

    private func resolveSessionNextAppId(groupId: UUID, itemIds: [String], fallbackNextId: String, useSession: Bool, isHUDVisible: Bool) -> String {
        let result = CycleSessionLogic.nextId(
            state: cycleSessionState,
            groupId: groupId,
            currentItemIds: itemIds,
            fallbackNextId: fallbackNextId,
            useSession: useSession,
            isHUDVisible: isHUDVisible,
            now: Date(),
            timeout: cycleSessionTimeout
        )
        cycleSessionState = result.nextState
        return result.nextId
    }

    private func currentFrontmostApplicationId() -> String? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              let bundleId = app.bundleIdentifier else {
            return nil
        }
        return "\(bundleId)::\(app.processIdentifier)"
    }
    
    private func getHUDItems(for group: AppGroup) -> [HUDAppItem] {
        var items: [HUDAppItem]

        if group.shouldOpenAppIfNeeded {
            // Create items for all apps in group, with separate entries for each running instance
            items = []
            for appItem in group.apps {
                let runningApps = NSRunningApplication.runningApplications(withBundleIdentifier: appItem.bundleIdentifier)
                    .filter { $0.activationPolicy == .regular }

                if runningApps.isEmpty {
                    // App not running - add a single non-running item
                    items.append(HUDAppItem(
                        bundleId: appItem.bundleIdentifier,
                        name: appItem.name,
                        icon: getIcon(for: appItem)
                    ))
                } else {
                    // App has one or more running instances - add each one
                    for runningApp in runningApps {
                        items.append(HUDAppItem(
                            runningApp: runningApp,
                            name: appItem.name,
                            icon: getIcon(for: appItem)
                        ))
                    }
                }
            }
        } else {
            // Original logic: only running apps, sorted by group order, with separate entries for each instance
            let runningApps = getRunningApps(in: group)
            items = runningApps.map { app in
                HUDAppItem(runningApp: app)
            }
        }

        // For apps with multiple running instances (profiles), hide entries whose windows
        // are all minimized — we can't reliably restore them without Accessibility permission.
        // Hidden apps (Cmd+H) are NOT filtered: isHidden==true means unhide()+activate()
        // will restore them reliably. Only minimized windows (isHidden==false, no on-screen
        // windows) are excluded. Single-instance apps are always kept.
        // If ALL instances of a multi-profile app are minimized, keep one so the app
        // doesn't disappear from the HUD entirely.
        items = HUDItemFilter.filter(
            items,
            isHidden: { pid in NSRunningApplication(processIdentifier: pid)?.isHidden == true },
            visibleWindowOwners: OnScreenWindows.owners
        )

        // Apply MRU sort
        let itemIds = items.map { $0.id }
        let itemBundleIds = items.map { $0.bundleId }
        let groupBundleIds = group.apps.map { $0.bundleIdentifier }
        let sortedIndices = AppCyclingLogic.sortedByMRU(
            itemIds: itemIds,
            itemBundleIds: itemBundleIds,
            mruOrder: group.mruOrder,
            groupBundleIds: groupBundleIds
        )
        return sortedIndices.map { items[$0] }
    }
    
    private func getRunningApps(in group: AppGroup) -> [NSRunningApplication] {
        let workspace = NSWorkspace.shared
        let runningApps = workspace.runningApplications
        let groupBundleIds = Set(group.apps.map { $0.bundleIdentifier })
        
        let filteredApps = runningApps.filter { app in
            guard let bundleId = app.bundleIdentifier else { return false }
            return groupBundleIds.contains(bundleId) && app.activationPolicy == .regular
        }
        
        // Sort by group order (bundle ID order), then by PID for stable ordering of instances
        return filteredApps.sorted { app1, app2 in
            let index1 = group.apps.firstIndex { $0.bundleIdentifier == app1.bundleIdentifier } ?? Int.max
            let index2 = group.apps.firstIndex { $0.bundleIdentifier == app2.bundleIdentifier } ?? Int.max
            if index1 != index2 {
                return index1 < index2
            }
            // Same bundle ID - sort by PID for stable ordering of instances
            return app1.processIdentifier < app2.processIdentifier
        }
    }
    
    private func getIcon(for appItem: AppItem) -> NSImage? {
        IconCache.shared.getIcon(for: appItem)
    }
    
    private func activateOrLaunch(bundleId: String, pid: pid_t? = nil) {
        if let pid = pid {
            // Activate specific instance by PID
            let runningApps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId)
            if let app = runningApps.first(where: { $0.processIdentifier == pid }) {
                activateRunningApp(app, bundleId: bundleId)
                return
            }
        }
        // Fallback: activate by bundle ID (first match) or launch
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first {
             activateRunningApp(app, bundleId: bundleId)
        } else {
             launchApp(bundleIdentifier: bundleId)
        }
    }

    private func activateRunningApp(_ app: NSRunningApplication, bundleId: String) {
        unhideRunningApp(app)
        _ = activateRunningAppInstance(app)
        let pid = app.processIdentifier
        AppSwitchIntent.current.restoreWindowsIfNeeded(
            hasVisibleWindows: { OnScreenWindows.hasWindows(for: pid) },
            reactivate: { [weak self] in _ = self?.activateRunningAppInstance(app) },
            reopen: { [weak self] in self?.launchApp(bundleIdentifier: bundleId) }
        )
    }

    /// Launch an app by bundle identifier
    func launchApp(bundleIdentifier: String) {
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else {
            print("Could not find app with bundle identifier: \(bundleIdentifier)")
            return
        }
        
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        
        NSWorkspace.shared.openApplication(at: appURL, configuration: configuration) { app, error in
            if let error = error {
                print("Failed to launch app: \(error)")
            }
        }
    }
}
