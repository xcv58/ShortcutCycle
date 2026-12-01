import XCTest

#if canImport(ShortcutCycleCore)
@testable import ShortcutCycleCore
#endif
@testable import ShortcutCycle

@MainActor
final class AppSwitcherTests: XCTestCase {
    private final class MockTimerScheduler: TimerScheduler {
        private var scheduledTimers: [(Timer, (Timer) -> Void)] = []

        func schedule(timeInterval: TimeInterval, repeats: Bool, block: @escaping (Timer) -> Void) -> Timer {
            let timer = Timer(timeInterval: timeInterval, repeats: repeats) { _ in }
            scheduledTimers.append((timer, block))
            return timer
        }

        @discardableResult
        func fireLastTimer() -> Bool {
            guard let timer = scheduledTimers.popLast() else {
                return false
            }
            timer.1(timer.0)
            return true
        }
    }

    private var switcher: AppSwitcher!
    private var originalShowHUDValue: Any?

    override func setUp() async throws {
        switcher = AppSwitcher.shared
        originalShowHUDValue = UserDefaults.standard.object(forKey: "showHUD")
        NSApp?.unhide(nil)
    }

    override func tearDown() async throws {
        if let originalShowHUDValue {
            UserDefaults.standard.set(originalShowHUDValue, forKey: "showHUD")
        } else {
            UserDefaults.standard.removeObject(forKey: "showHUD")
        }

        // Restore default closures on the shared singleton so in-flight
        // DispatchQueue.main.asyncAfter blocks in activateRunningApp (fired 0.1s
        // after handleShortcut) call the real APIs rather than test stubs.
        switcher.unhideRunningApp = { app in
            app.unhide()
        }
        switcher.activateRunningAppInstance = { app in
            if NSApp?.isActive == true {
                NSApp?.yieldActivation(to: app)
                return app.activate(from: .current, options: .activateAllWindows)
            }
            return app.activate(options: .activateAllWindows)
        }
        switcher.isRunningAppActive = { app in
            app.isActive
        }
        switcher.hideRunningApp = { app in
            app.hide()
        }
        HUDManager.shared.hide()
        NSApp?.unhide(nil)
    }

    private func singleRegularRunningApp() throws -> NSRunningApplication {
        guard let app = NSWorkspace.shared.runningApplications.first(where: { candidate in
            guard candidate.activationPolicy == .regular,
                  let bundleId = candidate.bundleIdentifier else {
                return false
            }
            return NSRunningApplication.runningApplications(withBundleIdentifier: bundleId)
                .filter { $0.activationPolicy == .regular }
                .count == 1
        }) else {
            throw XCTSkip("Requires a bundle with exactly one regular-policy running app")
        }
        return app
    }

    private func makeStoreAndGroup(for app: NSRunningApplication) throws -> (GroupStore, AppGroup) {
        let bundleId = try XCTUnwrap(app.bundleIdentifier)
        let suiteName = "AppSwitcherSingleAppTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        let store = GroupStore(userDefaults: defaults, backupDebounceInterval: 3600)
        let group = AppGroup(
            name: "Single Running App",
            apps: [AppItem(bundleIdentifier: bundleId, name: app.localizedName ?? bundleId)],
            openAppIfNeeded: false
        )
        store.groups = [group]
        return (store, group)
    }

    func testRunningOnlySingletonLeavesBlindCycleReadyForNewlyRunningApp() throws {
        UserDefaults.standard.set(false, forKey: "showHUD")
        let suite = "ChangingRunningApps-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = GroupStore(userDefaults: defaults, autoBackupEnabled: false)
        let items = ["a", "b", "c"].map {
            HUDAppItem(bundleId: "test.shortcutcycle.\(UUID()).\($0)", pid: 1, name: $0)
        }
        let a = items[0], b = items[1], c = items[2]
        var group = AppGroup(name: "Running only", apps: items.map { AppItem(bundleIdentifier: $0.bundleId, name: $0.name) })
        group.lastActiveAppBundleId = c.id
        store.groups = [group]
        switcher.cycle(in: store.groups[0], items: [a, c], store: store, frontmostAppId: "outside")
        XCTAssertEqual(store.groups[0].lastActiveAppBundleId, c.id)
        switcher.cycle(in: store.groups[0], items: [a], store: store, frontmostAppId: "outside")
        XCTAssertEqual(store.groups[0].lastActiveAppBundleId, a.id)
        switcher.cycle(in: store.groups[0], items: [a, b, c], store: store, frontmostAppId: a.id)
        XCTAssertEqual(store.groups[0].lastActiveAppBundleId, b.id)
    }

    func testBlindCycleContinuesFromActuallyLaunchedItemWhileFocusCatchesUp() throws {
        UserDefaults.standard.set(false, forKey: "showHUD")
        let suite = "AllAppsStopped-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = GroupStore(userDefaults: defaults, autoBackupEnabled: false)
        let stopped = ["a", "b", "c"].map { HUDAppItem(bundleId: "test.shortcutcycle.\(UUID()).\($0)", name: $0, icon: nil) }
        let running = stopped.map { HUDAppItem(bundleId: $0.bundleId, pid: 1, name: $0.name) }
        var group = AppGroup(name: "Open if needed", apps: stopped.map { AppItem(bundleIdentifier: $0.bundleId, name: $0.name) }, openAppIfNeeded: true)
        group.lastActiveAppBundleId = stopped[2].id
        store.groups = [group]
        defer { LaunchOverlayManager.shared.dismiss() }

        switcher.cycle(in: store.groups[0], items: stopped, store: store, frontmostAppId: "outside")
        XCTAssertEqual(store.groups[0].lastActiveAppBundleId, stopped[0].id)
        switcher.cycle(in: store.groups[0], items: [running[0], stopped[1], stopped[2]], store: store, frontmostAppId: "outside")
        XCTAssertEqual(store.groups[0].lastActiveAppBundleId, stopped[1].id)
        switcher.cycle(in: store.groups[0], items: [running[1], running[0], stopped[2]], store: store, frontmostAppId: "outside")
        XCTAssertEqual(store.groups[0].lastActiveAppBundleId, stopped[2].id)
        switcher.cycle(in: store.groups[0], items: running.reversed(), store: store, frontmostAppId: "outside")
        XCTAssertEqual(store.groups[0].lastActiveAppBundleId, running[0].id)
    }

    func testAppSwitchDoesNotHideTheMenuBarApp() throws {
        guard let app = NSApp else {
            throw XCTSkip("Requires a hosted NSApplication to verify hidden-state behavior")
        }

        app.unhide(nil)

        guard let targetApp = NSWorkspace.shared.frontmostApplication?.activationPolicy == .regular
            ? NSWorkspace.shared.frontmostApplication
            : NSWorkspace.shared.runningApplications.first(where: {
                $0.activationPolicy == .regular && $0.bundleIdentifier != nil
            })
        else {
            throw XCTSkip("Requires at least one regular-policy app to be running")
        }
        let bundleId = try XCTUnwrap(targetApp.bundleIdentifier)

        let suiteName = "AppSwitcherTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)

        let store = GroupStore(userDefaults: defaults, backupDebounceInterval: 3600)
        let group = AppGroup(
            name: "Switch Test",
            apps: [AppItem(bundleIdentifier: bundleId, name: targetApp.localizedName ?? bundleId)]
        )
        store.groups = [group]

        UserDefaults.standard.set(false, forKey: "showHUD")

        switcher.unhideRunningApp = { _ in }
        switcher.activateRunningAppInstance = { _ in true }

        switcher.handleShortcut(for: group, store: store)

        XCTAssertEqual(app.isHidden, false, "Switching apps should not hide the menu bar app itself")
    }

    func testFrontmostSingleRunningAppWithHUDEnabledHidesImmediatelyWithoutHUDSession() async throws {
        let app = try singleRegularRunningApp()
        let (store, group) = try makeStoreAndGroup(for: app)

        var hideCount = 0
        switcher.isRunningAppActive = { _ in true }
        switcher.hideRunningApp = { _ in hideCount += 1 }
        switcher.activateRunningAppInstance = { _ in
            XCTFail("A frontmost single app should hide instead of being reactivated")
            return true
        }
        UserDefaults.standard.set(true, forKey: "showHUD")

        switcher.handleShortcut(for: group, store: store)

        XCTAssertEqual(hideCount, 1, "A sole frontmost app should hide on key-down even when HUD is enabled")
        XCTAssertFalse(HUDManager.shared.isSessionActive, "The frontmost single-app toggle must not create a HUD session")

        try await Task.sleep(nanoseconds: 250_000_000)

        XCTAssertFalse(HUDManager.shared.isVisible, "Holding cannot reveal a HUD that was never scheduled")
    }

    func testBackgroundSingleRunningAppWithHUDEnabledKeepsDelayedHUDBehavior() async throws {
        let app = try singleRegularRunningApp()
        let (store, group) = try makeStoreAndGroup(for: app)
        let manager = HUDManager.shared
        let savedPresentHUDWindow = manager.presentHUDWindow
        let savedActivatePendingTargetApp = manager.activatePendingTargetApp
        let savedTimerScheduler = manager.timerScheduler
        let timerScheduler = MockTimerScheduler()
        defer {
            manager.activatePendingTargetApp = { _ in }
            manager.hide()
            manager.presentHUDWindow = savedPresentHUDWindow
            manager.activatePendingTargetApp = savedActivatePendingTargetApp
            manager.timerScheduler = savedTimerScheduler
        }

        var hideCount = 0
        var activationCount = 0
        switcher.isRunningAppActive = { _ in false }
        switcher.hideRunningApp = { _ in hideCount += 1 }
        manager.timerScheduler = timerScheduler
        manager.presentHUDWindow = { _ in }
        manager.activatePendingTargetApp = { _ in activationCount += 1 }
        UserDefaults.standard.set(true, forKey: "showHUD")

        switcher.handleShortcut(for: group, store: store)

        XCTAssertEqual(hideCount, 0, "A background single app must not be hidden")
        XCTAssertEqual(activationCount, 0, "Activation should remain deferred until shortcut release")
        XCTAssertTrue(manager.isSessionActive, "The background single-app path should prepare the normal HUD session")
        XCTAssertFalse(manager.isVisible, "The HUD should retain its presentation delay")

        XCTAssertTrue(timerScheduler.fireLastTimer(), "The HUD presentation delay should be scheduled")
        await Task.yield()

        XCTAssertTrue(manager.isVisible, "Holding a background single-app shortcut should reveal the HUD after the normal delay")
    }

    func testFrontmostSingleRunningAppWithoutHUDHidesImmediately() throws {
        let app = try singleRegularRunningApp()
        let (store, group) = try makeStoreAndGroup(for: app)
        var hideCount = 0

        switcher.isRunningAppActive = { _ in true }
        switcher.hideRunningApp = { _ in hideCount += 1 }
        switcher.activateRunningAppInstance = { _ in
            XCTFail("A frontmost single app should toggle away instead of being reactivated")
            return true
        }
        UserDefaults.standard.set(false, forKey: "showHUD")

        switcher.handleShortcut(for: group, store: store)

        XCTAssertEqual(hideCount, 1, "HUD-disabled shortcuts should retain immediate single-app toggling")
        XCTAssertFalse(HUDManager.shared.isSessionActive)
    }
}
