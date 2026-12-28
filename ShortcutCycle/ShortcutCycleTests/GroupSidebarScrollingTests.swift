import AppKit
import SwiftUI
import XCTest
#if canImport(ShortcutCycleCore)
import ShortcutCycleCore
#endif
@testable import ShortcutCycle

@MainActor
final class GroupSidebarScrollingTests: XCTestCase {
    func testNextGroupRevealsRowsBeyondTheBottomEdge() async throws {
        try await withSidebar { store, table in
            let firstOffscreen = NSMaxRange(table.rows(in: table.visibleRect))
            guard firstOffscreen > 0, firstOffscreen < store.groups.count else {
                return XCTFail("Expected a scrollable sidebar with some visible groups")
            }
            // Follow the same store updates as the Next Group command.
            for row in 1...firstOffscreen {
                store.selectedGroupId = store.groups[row].id
                try await assertVisibleSelection(row, in: table)
            }
        }
    }

    func testWrappingBetweenFirstAndLastGroupRevealsTheSelection() async throws {
        try await withSidebar { store, table in
            let last = store.groups.count - 1
            store.selectedGroupId = store.groups[last].id
            try await assertVisibleSelection(last, in: table)
            store.selectedGroupId = store.groups[0].id
            try await assertVisibleSelection(0, in: table)
        }
    }

    func testRevealsPreselectedGroupAndLatestSelectionAfterRapidChanges() async throws {
        try await withSidebar(initialRow: 18) { store, table in
            for row in (2...17).reversed() {
                store.selectedGroupId = store.groups[row].id
                await Task.yield()
            }
            try await assertVisibleSelection(2, in: table)
        }
    }

    private func withSidebar(
        initialRow: Int = 0,
        _ test: (GroupStore, NSTableView) async throws -> Void
    ) async throws {
        let suite = "GroupSidebarScrolling-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let groups = (1...24).map { AppGroup(name: "Group \($0)") }
        defaults.set(try JSONEncoder().encode(groups), forKey: "ShortcutCycle.Groups")
        let store = GroupStore(userDefaults: defaults, autoBackupEnabled: false)
        store.selectedGroupId = groups[initialRow].id
        let host = NSHostingController(rootView:
            GroupSettingsView()
                .environmentObject(store)
                .defaultAppStorage(defaults)
                .frame(width: 800, height: 480)
        )
        let panel = NSPanel(contentRect: NSRect(x: -20000, y: -20000, width: 800, height: 480),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.hidesOnDeactivate = false
        panel.contentViewController = host
        panel.orderBack(nil)
        defer {
            panel.orderOut(nil)
            panel.contentViewController = nil
        }

        func sidebar(in view: NSView) -> NSTableView? {
            if let table = view as? NSTableView, table.numberOfRows == groups.count { return table }
            return view.subviews.compactMap { sidebar(in: $0) }.first
        }
        for _ in 0..<100 {
            host.view.layoutSubtreeIfNeeded()
            if let table = sidebar(in: host.view), table.visibleRect.height > 0 {
                try await assertVisibleSelection(initialRow, in: table)
                try await test(store, table)
                return
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("The group sidebar did not load")
    }

    private func assertVisibleSelection(
        _ row: Int, in table: NSTableView, file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        // AppKit applies the SwiftUI selection and scrolling on subsequent layout passes.
        for _ in 0..<100 {
            let rect = table.rect(ofRow: row)
            if table.selectedRow == row, rect.height > 0,
               rect.minY >= table.visibleRect.minY, rect.maxY <= table.visibleRect.maxY { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail(
            "Expected row \(row) (\(table.rect(ofRow: row))) fully inside \(table.visibleRect). " +
            "Selected row was \(table.selectedRow).",
            file: file, line: line
        )
    }
}
