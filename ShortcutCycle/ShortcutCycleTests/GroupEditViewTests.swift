import XCTest
import AppKit
import SwiftUI
#if canImport(ShortcutCycleCore)
@testable import ShortcutCycleCore
#endif
@testable import ShortcutCycle

@MainActor
final class GroupEditViewTests: XCTestCase {

    private final class RunningCandidatesProviderSpy {
        private(set) var calls: [[AppItem]] = []

        func provider(_ apps: [AppItem]) -> [AppItem] {
            calls.append(apps)
            return []
        }
    }

    private final class ReorderState {
        var session: AppReorderSession?
    }

    private var userDefaults: UserDefaults!
    private var store: GroupStore!
    private var window: NSWindow?
    private var suiteName: String!

    override func setUp() {
        super.setUp()

        suiteName = "GroupEditViewTests-\(UUID().uuidString)"
        userDefaults = UserDefaults(suiteName: suiteName)
        userDefaults.removePersistentDomain(forName: suiteName)
        store = GroupStore(userDefaults: userDefaults)
    }

    override func tearDown() {
        window?.orderOut(nil)
        window = nil

        if let suiteName {
            userDefaults?.removePersistentDomain(forName: suiteName)
        }

        store = nil
        userDefaults = nil
        suiteName = nil
        super.tearDown()
    }

    func testCyclingModeUsesSegmentedControlWhenEditorIsWide() throws {
        let hostingView = hostGroupEditView(width: 720)

        XCTAssertNotNil(
            findSubview(ofType: NSSegmentedControl.self, in: hostingView),
            "Wide layouts should keep the Cycling Mode control segmented."
        )
    }

    func testNarrowEditorAvoidsSegmentedCyclingModeControl() {
        let hostingView = hostGroupEditView(width: 320)

        XCTAssertNil(
            findSubview(ofType: NSSegmentedControl.self, in: hostingView),
            "Narrow layouts should avoid rendering the Cycling Mode control as a segmented control."
        )
    }

    func testCyclingModeFallsBackToFunctionalMenuAndPersistsSelection() throws {
        var group = try XCTUnwrap(store.groups.first)
        group.openAppIfNeeded = false
        store.updateGroup(group)
        let groupId = group.id
        let hostingView = try hostCyclingModePicker(groupId: groupId)
        XCTAssertNil(findSubview(ofType: NSSegmentedControl.self, in: hostingView))

        try selectCyclingMode(
            "All apps (open if needed)",
            currentlySelected: "Running apps only",
            in: hostingView
        )
        XCTAssertEqual(store.groups.first?.openAppIfNeeded, true)

        // Reopen from persisted settings, as the real editor does after dismissal.
        store = GroupStore(userDefaults: userDefaults)
        let reopenedView = try hostCyclingModePicker(groupId: groupId)
        try selectCyclingMode(
            "Running apps only",
            currentlySelected: "All apps (open if needed)",
            in: reopenedView
        )
        XCTAssertEqual(store.groups.first?.openAppIfNeeded, false)
        XCTAssertEqual(GroupStore(userDefaults: userDefaults).groups.first?.openAppIfNeeded, false)
    }

    func testRunningAppsQuickAddSectionVisibilityDependsOnCandidates() {
        XCTAssertTrue(
            GroupEditView.shouldShowRunningAppQuickAddSection([AppItem(bundleIdentifier: "com.test.mail", name: "Mail")])
        )
        XCTAssertFalse(GroupEditView.shouldShowRunningAppQuickAddSection([]))
    }

    func testAppPickerPresentsAsSheetForVisibleSettingsWindow() {
        let settingsWindow = MockWindow(
            identifier: NSUserInterfaceItemIdentifier("settings"),
            isVisible: true,
            isOnActiveSpace: true
        )

        switch AppPickerPanelPresentation.destination(in: [settingsWindow]) {
        case .sheet(let owner):
            XCTAssertTrue(owner === settingsWindow)
        case .standalone:
            XCTFail("A visible Settings window should own the app picker sheet.")
        }
    }

    func testAppPickerUsesStandalonePanelWithoutVisibleSettingsWindow() {
        let hiddenSettingsWindow = MockWindow(
            identifier: NSUserInterfaceItemIdentifier("settings"),
            isVisible: false,
            isOnActiveSpace: true
        )

        switch AppPickerPanelPresentation.destination(in: [hiddenSettingsWindow]) {
        case .sheet:
            XCTFail("A hidden Settings window cannot own the app picker sheet.")
        case .standalone:
            break
        }
    }

    func testAccessibilityReorderDestinationsRespectBoundaries() {
        XCTAssertNil(
            AppAccessibilityReorder.destination(for: 0, direction: .earlier, count: 3)
        )
        XCTAssertEqual(
            AppAccessibilityReorder.destination(for: 1, direction: .earlier, count: 3),
            0
        )
        XCTAssertEqual(
            AppAccessibilityReorder.destination(for: 1, direction: .later, count: 3),
            3
        )
        XCTAssertNil(
            AppAccessibilityReorder.destination(for: 2, direction: .later, count: 3)
        )
        XCTAssertNil(
            AppAccessibilityReorder.destination(for: -1, direction: .earlier, count: 3)
        )
        XCTAssertNil(
            AppAccessibilityReorder.destination(for: 3, direction: .later, count: 3)
        )
    }

    func testHUDMotionPolicyDisablesSelectionMotionWhenRequested() {
        XCTAssertFalse(HUDMotionPolicy.shouldAnimateSelection(reduceMotion: true))
        XCTAssertTrue(HUDMotionPolicy.shouldAnimateSelection(reduceMotion: false))
        XCTAssertEqual(
            HUDMotionPolicy.iconScale(isActive: true, isHovering: true, reduceMotion: true),
            1.0
        )
        XCTAssertEqual(
            HUDMotionPolicy.iconScale(isActive: true, isHovering: false, reduceMotion: false),
            1.15
        )
        XCTAssertEqual(
            HUDMotionPolicy.iconScale(isActive: false, isHovering: true, reduceMotion: false),
            1.08
        )
        XCTAssertEqual(
            HUDMotionPolicy.iconScale(isActive: false, isHovering: false, reduceMotion: false),
            1.0
        )
    }

    func testHUDAppKitHoverViewEmitsOnlyHoverTransitions() {
        let hoverView = HUDAppKitHoverView()
        var transitions: [Bool] = []
        hoverView.onHoverChange = { transitions.append($0) }

        hoverView.updateHovering(true)
        hoverView.updateHovering(true)
        hoverView.updateHovering(false)
        hoverView.updateHovering(false)

        XCTAssertEqual(transitions, [true, false])
        XCTAssertFalse(hoverView.isHovering)
    }

    func testHUDAppKitHoverViewReplacesItsTrackingAreaWithoutAccumulating() throws {
        let hoverView = HUDAppKitHoverView(frame: NSRect(x: 0, y: 0, width: 96, height: 96))

        hoverView.updateTrackingAreas()
        let firstTrackingArea = try XCTUnwrap(hoverView.managedTrackingArea)
        XCTAssertTrue(hoverView.trackingAreas.contains { $0 === firstTrackingArea })

        hoverView.updateTrackingAreas()
        let secondTrackingArea = try XCTUnwrap(hoverView.managedTrackingArea)

        XCTAssertFalse(firstTrackingArea === secondTrackingArea)
        XCTAssertFalse(hoverView.trackingAreas.contains { $0 === firstTrackingArea })
        XCTAssertTrue(hoverView.trackingAreas.contains { $0 === secondTrackingArea })
        XCTAssertEqual(
            hoverView.trackingAreas.filter { $0.owner as? HUDAppKitHoverView === hoverView }.count,
            1
        )
    }

    func testHUDAppKitHoverViewCleanupResetsStateAndDetachesCallback() {
        let hoverView = HUDAppKitHoverView(frame: NSRect(x: 0, y: 0, width: 96, height: 96))
        var transitions: [Bool] = []
        hoverView.onHoverChange = { transitions.append($0) }
        hoverView.updateTrackingAreas()
        hoverView.updateHovering(true)

        hoverView.stopTracking()

        XCTAssertEqual(transitions, [true])
        XCTAssertFalse(hoverView.isHovering)
        XCTAssertNil(hoverView.managedTrackingArea)
        XCTAssertNil(hoverView.onHoverChange)
    }

    func testHUDAppKitHoverBridgeUpdatesRenderedHoverAppearance() throws {
        let icon = NSImage(size: NSSize(width: 64, height: 64))
        icon.lockFocus()
        NSColor.systemBlue.setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: 64, height: 64)).fill()
        icon.unlockFocus()

        let app = HUDAppItem(id: "com.test.hover", name: "Hover", icon: icon, isRunning: true)
        let hostingView = hostView(
            AnyView(
                HUDAppButton(app: app, icon: icon, isActive: false, onSelect: nil)
                    .frame(width: 96, height: 96)
            ),
            width: 96,
            height: 96
        )
        let hoverView = try XCTUnwrap(findSubview(ofType: HUDAppKitHoverView.self, in: hostingView))
        let restingSnapshot = try XCTUnwrap(snapshotData(of: hostingView))

        hoverView.updateHovering(true)
        drainMainRunLoop(timeout: 0.3)
        hostingView.layoutSubtreeIfNeeded()
        hostingView.displayIfNeeded()

        let hoveredSnapshot = try XCTUnwrap(snapshotData(of: hostingView))
        XCTAssertNotEqual(restingSnapshot, hoveredSnapshot)
        XCTAssertTrue(hoverView.isHovering)
    }

    func testHorizontalHUDCentersSmallAppGroupsWithoutScrollView() throws {
        let icon = NSImage(size: NSSize(width: 32, height: 32))
        let apps = [
            HUDAppItem(id: "com.test.calendar", name: "Calendar", icon: icon, isRunning: true),
            HUDAppItem(id: "com.test.mail", name: "Mail", icon: nil, isRunning: true)
        ]
        let hostingView = hostFittingView(
            AnyView(
                AppSwitcherHUDView(
                    apps: apps,
                    activeAppId: apps[0].id,
                    shortcutString: "⌥ + 1"
                )
            )
        )
        let hoverViews = findSubviews(ofType: HUDAppKitHoverView.self, in: hostingView)
        let itemFrames = hoverViews.map { $0.convert($0.bounds, to: hostingView) }
        let leftMargin = try XCTUnwrap(itemFrames.map(\.minX).min())
        let rightMargin = hostingView.bounds.maxX - (try XCTUnwrap(itemFrames.map(\.maxX).max()))

        XCTAssertNil(findSubview(ofType: NSScrollView.self, in: hostingView))
        XCTAssertEqual(hoverViews.count, apps.count)
        XCTAssertEqual(leftMargin, rightMargin, accuracy: 1.0)
    }

    func testGridHUDKeepsSelectableAccessibleCellsForAppsWithoutIcons() async throws {
        let app = NSApplication.shared
        let key = "AXEnhancedUserInterface" as NSString
        let read = NSSelectorFromString("accessibilityAttributeValue:")
        let write = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        let previous = app.perform(read, with: key)?.takeUnretainedValue() as? NSNumber
        _ = app.perform(write, with: NSNumber(value: true), with: key)
        defer { _ = app.perform(write, with: previous ?? NSNumber(value: false), with: key) }

        let icon = NSImage(size: NSSize(width: 32, height: 32))
        let apps = (0..<6).map { index in
            HUDAppItem(
                id: "com.test.grid.\(index)",
                name: "Grid \(index)",
                icon: index == 0 ? nil : icon,
                isRunning: true
            )
        }
        let hostingView = hostFittingView(
            AnyView(
                AppSwitcherHUDView(
                    apps: apps,
                    activeAppId: apps[0].id,
                    shortcutString: "⌥ + 1"
                )
            )
        )

        XCTAssertNotNil(findSubview(ofType: NSScrollView.self, in: hostingView))
        let cells = findSubviews(ofType: HUDAppKitHoverView.self, in: hostingView)
        XCTAssertEqual(cells.count, apps.count, "Apps without icons still occupy their keyboard navigation slots")

        window?.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        window?.orderBack(nil)
        func attribute(_ node: NSObject, _ name: String) -> AnyObject? {
            let selector = NSSelectorFromString(name)
            guard node.responds(to: selector) else { return nil }
            return node.perform(selector)?.takeUnretainedValue()
        }
        func buttonLabels(_ node: NSObject) -> [String] {
            if attribute(node, "accessibilityRole") as? String == NSAccessibility.Role.button.rawValue,
               let label = attribute(node, "accessibilityLabel") as? String {
                return [label]
            }
            let children = attribute(node, "accessibilityChildren") as? [NSObject] ?? []
            return children.flatMap(buttonLabels)
        }
        for _ in 0..<40 where buttonLabels(hostingView).count < apps.count {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(Set(buttonLabels(hostingView)), Set(apps.map(\.name)))
    }

    func testGroupSwitchKeepsSharedGridItemsAndRefreshesRunningApps() throws {
        let shared = AppItem(bundleIdentifier: "com.test.shared", name: "Shared")
        let other = AppItem(bundleIdentifier: "com.test.other", name: "Other")
        let first = AppGroup(name: "First", apps: [shared])
        let second = AppGroup(name: "Second", apps: [shared, other])
        store.groups = [first, second]
        let spy = RunningCandidatesProviderSpy()
        func editor(_ group: AppGroup) -> AnyView {
            AnyView(
                GroupEditView(groupId: group.id, runningAppCandidatesProvider: spy.provider)
                    .environmentObject(store)
                    .frame(width: 720, height: 720)
            )
        }
        let host = hostView(editor(first), width: 720, height: 720)
        let source = try XCTUnwrap(findSubview(ofType: AppReorderDragSource.SourceView.self, in: host))
        for group in [second, first] {
            host.rootView = editor(group)
            XCTAssertTrue(drainMainRunLoop(timeout: 2) { spy.calls.last == group.apps })
            host.layoutSubtreeIfNeeded()
            XCTAssertTrue(source.isDescendant(of: host), "Switching groups should keep the shared app mounted.")
        }
        XCTAssertEqual(spy.calls, [first.apps, second.apps, first.apps])
    }

    func testRunningAppCandidatesDoNotRefreshForPureReorder() throws {
        let groupId = try XCTUnwrap(store.groups.first?.id)
        let app1 = AppItem(bundleIdentifier: "com.test.alpha", name: "Alpha")
        let app2 = AppItem(bundleIdentifier: "com.test.beta", name: "Beta")
        let app3 = AppItem(bundleIdentifier: "com.test.gamma", name: "Gamma")
        let providerSpy = RunningCandidatesProviderSpy()

        store.addApp(app1, to: groupId)
        store.addApp(app2, to: groupId)

        _ = hostGroupEditView(width: 720, runningAppCandidatesProvider: providerSpy.provider)
        XCTAssertTrue(
            drainMainRunLoop(timeout: 2.0, until: { !providerSpy.calls.isEmpty }),
            "Hosting the editor should load initial running-app candidates"
        )
        let initialCallCount = providerSpy.calls.count

        store.replaceApps(in: groupId, with: [app2, app1])
        drainMainRunLoop()
        XCTAssertEqual(providerSpy.calls.count, initialCallCount)

        store.addApp(app3, to: groupId)
        XCTAssertTrue(
            drainMainRunLoop(timeout: 2.0, until: { providerSpy.calls.count >= initialCallCount + 1 }),
            "Adding an app should refresh running-app candidates"
        )
        XCTAssertEqual(providerSpy.calls.count, initialCallCount + 1)
        XCTAssertEqual(providerSpy.calls.last?.map(\.bundleIdentifier), [app2, app1, app3].map(\.bundleIdentifier))
    }

    func testAppReorderDelegateBuildsPreviewFromStoreApps() throws {
        let groupId = try XCTUnwrap(store.groups.first?.id)
        let app1 = AppItem(bundleIdentifier: "com.test.alpha", name: "Alpha")
        let app2 = AppItem(bundleIdentifier: "com.test.beta", name: "Beta")
        let app3 = AppItem(bundleIdentifier: "com.test.gamma", name: "Gamma")

        store.addApp(app1, to: groupId)
        store.addApp(app2, to: groupId)
        store.addApp(app3, to: groupId)

        let reorderState = ReorderState()
        reorderState.session = AppReorderSession(app: app1, apps: store.groups[0].apps)
        let delegate = makeReorderDelegate(
            item: app3,
            reorderState: reorderState,
            groupId: groupId
        )

        delegate.updatePreviewOrder()

        XCTAssertEqual(reorderState.session?.previewApps, [app2, app3, app1])
    }

    func testAppReorderDelegateUsesExistingPreviewForSubsequentHover() throws {
        let groupId = try XCTUnwrap(store.groups.first?.id)
        let app1 = AppItem(bundleIdentifier: "com.test.alpha", name: "Alpha")
        let app2 = AppItem(bundleIdentifier: "com.test.beta", name: "Beta")
        let app3 = AppItem(bundleIdentifier: "com.test.gamma", name: "Gamma")

        store.addApp(app1, to: groupId)
        store.addApp(app2, to: groupId)
        store.addApp(app3, to: groupId)

        let reorderState = ReorderState()
        reorderState.session = AppReorderSession(app: app1, apps: store.groups[0].apps)
        reorderState.session?.previewApps = [app2, app3, app1]
        let delegate = makeReorderDelegate(
            item: app2,
            reorderState: reorderState,
            groupId: groupId
        )

        delegate.updatePreviewOrder()

        XCTAssertEqual(reorderState.session?.previewApps, [app1, app2, app3])
    }

    func testAppReorderDelegateCommitPersistsPreviewAndClearsDragState() throws {
        let groupId = try XCTUnwrap(store.groups.first?.id)
        let app1 = AppItem(bundleIdentifier: "com.test.alpha", name: "Alpha")
        let app2 = AppItem(bundleIdentifier: "com.test.beta", name: "Beta")

        store.addApp(app1, to: groupId)
        store.addApp(app2, to: groupId)

        let reorderState = ReorderState()
        reorderState.session = AppReorderSession(app: app1, apps: store.groups[0].apps)
        reorderState.session?.previewApps = [app2, app1]
        let delegate = makeReorderDelegate(
            item: app2,
            reorderState: reorderState,
            groupId: groupId
        )

        delegate.commitPreviewOrder()

        let updatedApps = try XCTUnwrap(store.groups.first(where: { $0.id == groupId })?.apps)
        XCTAssertEqual(updatedApps, [app2, app1])
        XCTAssertNil(reorderState.session)
    }

    func testAbandonedNativeDragCannotChangeTheNextReorder() throws {
        let groupId = try XCTUnwrap(store.groups.first?.id)
        let apps = ["A", "B", "C"].map { AppItem(bundleIdentifier: "test.\($0)", name: $0) }
        store.replaceApps(in: groupId, with: apps)
        let state = ReorderState()
        let source = AppReorderDragSource.SourceView()
        let nativeSession = NSDraggingSession()
        source.onBegin = { state.session = AppReorderSession(app: apps[0], apps: apps) }
        source.onEnd = { state.session = nil }
        source.draggingSession(nativeSession, willBeginAt: .zero)
        makeReorderDelegate(item: apps[1], reorderState: state, groupId: groupId).updatePreviewOrder()
        XCTAssertEqual(state.session?.previewApps, [apps[1], apps[0], apps[2]])
        source.draggingSession(nativeSession, endedAt: .zero, operation: [])
        XCTAssertNil(state.session)
        XCTAssertEqual(store.groups.first?.apps, apps)

        source.onBegin = { state.session = AppReorderSession(app: apps[2], apps: apps) }
        source.draggingSession(nativeSession, willBeginAt: .zero)
        let destination = makeReorderDelegate(item: apps[0], reorderState: state, groupId: groupId)
        destination.updatePreviewOrder()
        destination.commitPreviewOrder()
        source.draggingSession(nativeSession, endedAt: .zero, operation: .move)
        XCTAssertEqual(store.groups.first?.apps, [apps[2], apps[0], apps[1]])
    }

    func testDropDoesNotOverwriteAnExternalChangeToGroupContents() throws {
        let groupId = try XCTUnwrap(store.groups.first?.id)
        let apps = ["A", "B", "C"].map { AppItem(bundleIdentifier: "test.\($0)", name: $0) }
        store.replaceApps(in: groupId, with: apps)
        let state = ReorderState()
        state.session = AppReorderSession(app: apps[1], apps: apps)
        let destination = makeReorderDelegate(item: apps[0], reorderState: state, groupId: groupId)
        destination.updatePreviewOrder()
        store.removeApp(apps[2], from: groupId)
        destination.commitPreviewOrder()
        XCTAssertEqual(store.groups.first?.apps, [apps[0], apps[1]])
        XCTAssertNil(state.session)
    }

    func testAppGridItemRendersRegularAndPlaceholderStates() {
        let app = AppItem(bundleIdentifier: "com.test.grid", name: "Grid App")

        let hostingView = hostView(
            AnyView(
                VStack {
                    AppGridItemView(app: app, isPlaceholder: false, onDelete: {})
                    AppGridItemView(app: app, isPlaceholder: true, onDelete: {})
                }
                .frame(width: 220, height: 260)
            ),
            width: 220,
            height: 260
        )

        XCTAssertGreaterThan(hostingView.fittingSize.width, 0)
        XCTAssertGreaterThan(hostingView.fittingSize.height, 0)
    }

    private func hostCyclingModePicker(groupId: UUID) throws -> NSHostingView<AnyView> {
        let group = try XCTUnwrap(store.groups.first { $0.id == groupId })
        window?.orderOut(nil)
        window?.contentView = nil
        return hostView(
            AnyView(
                GroupCyclingModePicker(group: group, selectedLanguage: "en")
                    .environmentObject(store)
                    .frame(width: 160, height: 40)
            ),
            width: 160,
            height: 40
        )
    }

    private func selectCyclingMode(
        _ title: String,
        currentlySelected: String,
        in hostingView: NSHostingView<AnyView>
    ) throws {
        let window = try XCTUnwrap(hostingView.window)
        var openedMenu = false
        let observer = NotificationCenter.default.addObserver(
            forName: NSMenu.didBeginTrackingNotification,
            object: nil,
            queue: .main
        ) { notification in
            MainActor.assumeIsolated {
                guard let menu = notification.object as? NSMenu else { return }
                openedMenu = true
                // SwiftUI may populate menu items as tracking begins.
                DispatchQueue.main.async {
                    defer { menu.cancelTracking() }
                    XCTAssertNotNil(menu.item(withTitle: "Running apps only"))
                    XCTAssertNotNil(menu.item(withTitle: "All apps (open if needed)"))
                    XCTAssertEqual(menu.item(withTitle: currentlySelected)?.state, .on)
                    guard let index = menu.items.firstIndex(where: { $0.title == title }) else {
                        XCTFail("The Cycling Mode menu must contain the requested option.")
                        return
                    }
                    menu.performActionForItem(at: index)
                }
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        window.makeKeyAndOrderFront(nil)
        drainMainRunLoop()
        let point = hostingView.convert(
            NSPoint(x: hostingView.bounds.midX, y: hostingView.bounds.midY),
            to: nil
        )
        let timestamp = ProcessInfo.processInfo.systemUptime
        let mouseDown = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown, location: point, modifierFlags: [], timestamp: timestamp,
            windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1
        ))
        let mouseUp = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseUp, location: point, modifierFlags: [], timestamp: timestamp + 0.01,
            windowNumber: window.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 0
        ))
        // Older AppKit-backed pickers consume mouse-up in a tracking loop.
        // Newer SwiftUI controls receive it through the window dispatcher.
        NSApp.postEvent(mouseUp, atStart: false)
        window.sendEvent(mouseDown)
        window.sendEvent(mouseUp)
        drainMainRunLoop()
        XCTAssertTrue(openedMenu, "Clicking the narrow picker must open a native menu.")
    }

    private func hostGroupEditView(
        width: CGFloat,
        height: CGFloat = 600,
        runningAppCandidatesProvider: (([AppItem]) -> [AppItem])? = nil
    ) -> NSHostingView<AnyView> {
        let groupId = try! XCTUnwrap(store.groups.first?.id)
        let rootView: AnyView

        if let runningAppCandidatesProvider {
            rootView = AnyView(
                GroupEditView(groupId: groupId, runningAppCandidatesProvider: runningAppCandidatesProvider)
                    .environmentObject(store)
                    .frame(width: width, height: height)
            )
        } else {
            rootView = AnyView(
                GroupEditView(groupId: groupId)
                    .environmentObject(store)
                    .frame(width: width, height: height)
            )
        }

        return hostView(rootView, width: width, height: height)
    }

    private func hostView(
        _ rootView: AnyView,
        width: CGFloat,
        height: CGFloat
    ) -> NSHostingView<AnyView> {
        let hostingView = NSHostingView(rootView: rootView)
        let frame = NSRect(x: 0, y: 0, width: width, height: height)
        window = NSWindow(
            contentRect: frame,
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window?.contentView = hostingView
        window?.layoutIfNeeded()
        hostingView.layoutSubtreeIfNeeded()
        drainMainRunLoop()
        return hostingView
    }

    private func hostFittingView(_ rootView: AnyView) -> NSHostingView<AnyView> {
        let sizingView = NSHostingView(rootView: rootView)
        let fittingSize = sizingView.fittingSize
        return hostView(rootView, width: fittingSize.width, height: fittingSize.height)
    }

    @discardableResult
    private func drainMainRunLoop(
        timeout: TimeInterval = 0.1,
        until condition: (() -> Bool)? = nil
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)

        repeat {
            if condition?() == true {
                return true
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        } while Date() < deadline

        return condition?() ?? true
    }

    private func makeReorderDelegate(
        item: AppItem,
        reorderState: ReorderState,
        groupId: UUID
    ) -> AppReorderDelegate {
        AppReorderDelegate(
            item: item,
            session: Binding(
                get: { reorderState.session },
                set: { reorderState.session = $0 }
            ),
            store: store,
            groupId: groupId
        )
    }

    private func findSubview<ViewType: NSView>(ofType type: ViewType.Type, in root: NSView) -> ViewType? {
        if let match = root as? ViewType {
            return match
        }

        for subview in root.subviews {
            if let match = findSubview(ofType: type, in: subview) {
                return match
            }
        }

        return nil
    }

    private func findSubviews<ViewType: NSView>(ofType type: ViewType.Type, in root: NSView) -> [ViewType] {
        var matches: [ViewType] = []
        if let match = root as? ViewType {
            matches.append(match)
        }
        for subview in root.subviews {
            matches.append(contentsOf: findSubviews(ofType: type, in: subview))
        }
        return matches
    }

    private func snapshotData(of view: NSView) -> Data? {
        guard let representation = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            return nil
        }
        view.cacheDisplay(in: view.bounds, to: representation)
        return representation.representation(using: .png, properties: [:])
    }
}
