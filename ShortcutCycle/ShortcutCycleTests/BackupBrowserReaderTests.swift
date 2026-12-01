import SwiftUI
import KeyboardShortcuts
import XCTest
import os
@testable import ShortcutCycle
#if canImport(ShortcutCycleCore)
import ShortcutCycleCore
#endif

final class BackupBrowserReaderTests: XCTestCase {
    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory
    }

    private func encodedBackup(named name: String) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(SettingsExport(groups: [AppGroup(name: name)]))
    }

    func testListingOneHundredFilesAndPreviewingAdjacentSelections() async throws {
        let directory = try temporaryDirectory()
        let data = try encodedBackup(named: "Work")
        for index in 0..<100 {
            try data.write(to: directory.appendingPathComponent("backup \(index).json"))
        }
        var reads: [URL] = []
        let reader = BackupBrowserReader { url in
            reads.append(url)
            return try Data(contentsOf: url)
        }
        let files = await reader.list(in: directory)
        XCTAssertEqual(files.count, 100)
        XCTAssertTrue(reads.isEmpty)

        let first = await reader.pair(selected: files[0].url, comparing: files[1].url)
        XCTAssertEqual(first.0?.export.groups.first?.name, "Work")
        XCTAssertEqual(first.2?.hasChanges, false)
        XCTAssertEqual(reads, [files[0].url, files[1].url])

        let valid = await reader.isValid(files[1].url)
        XCTAssertTrue(valid)
        _ = await reader.pair(selected: files[1].url, comparing: files[2].url)
        XCTAssertEqual(reads, files.prefix(3).map(\.url))
    }

    @MainActor
    func testHostedBrowserReadsLatestPairThenVisibleRowsOffMain() async throws {
        let files = IsolatedAppSupportFileManager()
        let suite = "BackupBrowserHostedTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: files.appSupportURL)
        }
        let store = GroupStore(userDefaults: defaults, fileManager: files, autoBackupEnabled: false)
        let directory = store.backupDirectory
        let data = try encodedBackup(named: "Work")
        let start = Date(timeIntervalSinceReferenceDate: 123_456)
        var urls: [URL] = []
        for index in 0..<100 {
            let url = directory.appendingPathComponent("backup \(index).json")
            try data.write(to: url)
            try files.setAttributes([.creationDate: start.addingTimeInterval(Double(index))], ofItemAtPath: url.path)
            urls.append(url)
        }

        let reads = OSAllocatedUnfairLock(initialState: [(url: URL, mainThread: Bool)]())
        let reader = BackupBrowserReader { url in
            reads.withLock { $0.append((url, Thread.isMainThread)) }
            return try Data(contentsOf: url)
        }
        let host = NSHostingController(rootView: BackupBrowserView(reader: reader).environmentObject(store))
        let bounds = NSRect(x: 0, y: 0, width: 700, height: 500)
        let panel = NSPanel(contentRect: bounds, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        panel.hidesOnDeactivate = false
        panel.contentViewController = host
        panel.setContentSize(bounds.size)
        panel.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        panel.orderBack(nil)
        defer {
            panel.orderOut(nil)
            panel.contentViewController = nil
        }

        // The selection loads first; row tasks appear during a later SwiftUI layout.
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        var lastCount = 0
        var lastChange = ContinuousClock.now
        while ContinuousClock.now < deadline {
            host.view.layoutSubtreeIfNeeded()
            let count = reads.withLock { $0.count }
            if count != lastCount {
                lastCount = count
                lastChange = .now
            }
            if count > 2, lastChange.duration(to: .now) >= .milliseconds(250) { break }
            try await Task.sleep(for: .milliseconds(20))
        }

        let events = reads.withLock { $0 }
        let names = events.map { $0.url.lastPathComponent }
        let pair = urls.suffix(2).reversed().map(\.lastPathComponent)
        XCTAssertEqual(Array(names.prefix(2)), pair)
        XCTAssertGreaterThan(names.count, 2, "The mounted list should validate visible rows beyond the preview pair")
        XCTAssertLessThan(names.count, urls.count, "Opening the window should leave offscreen history unread")
        XCTAssertTrue(events.allSatisfy { !$0.mainThread })
        for name in pair {
            XCTAssertEqual(names.filter { $0 == name }.count, 1, "Sidebar validation must reuse the previewed file")
        }
        print("Hosted backup browser read \(names.count) of \(urls.count) files")
    }

    func testPreviewAndRestoreRecheckReplacementAndRemoval() async throws {
        let directory = try temporaryDirectory()
        let url = directory.appendingPathComponent("backup 1.json")
        let reader = BackupBrowserReader()
        try encodedBackup(named: "Original").write(to: url)
        let first = await reader.pair(selected: url, comparing: nil)
        let original = try XCTUnwrap(first.0)
        let matches = await reader.stillMatches(original)
        XCTAssertTrue(matches)

        try encodedBackup(named: "Replacement").write(to: url, options: .atomic)
        let matchesAfterReplacement = await reader.stillMatches(original)
        XCTAssertFalse(matchesAfterReplacement)
        let second = await reader.pair(selected: url, comparing: nil)
        let replacement = try XCTUnwrap(second.0)
        XCTAssertEqual(replacement.export.groups.first?.name, "Replacement")

        try Data("incomplete backup".utf8).write(to: url, options: .atomic)
        let invalidPair = await reader.pair(selected: url, comparing: nil)
        XCTAssertNil(invalidPair.0)
        let valid = await reader.isValid(url)
        XCTAssertFalse(valid)
        try FileManager.default.removeItem(at: url)
        let matchesAfterRemoval = await reader.stillMatches(replacement)
        XCTAssertFalse(matchesAfterRemoval)
    }

    func testRecoveryChoosesOlderRestorableFileAndSkipsConflictingAssignment() async throws {
        let directory = try temporaryDirectory()
        let reader = BackupBrowserReader()
        let unreadable = directory.appendingPathComponent("backup unreadable.json")
        try Data().write(to: unreadable)
        let groups = [AppGroup(name: "One"), AppGroup(name: "Two")]
        let f18 = ShortcutData(KeyboardShortcuts.Shortcut(.f18))
        let conflicting = SettingsExport(groups: groups, shortcuts: [
            groups[0].id.uuidString: f18, groups[1].id.uuidString: f18
        ])
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let rejected = directory.appendingPathComponent("backup conflict.json")
        try encoder.encode(conflicting).write(to: rejected)
        let unusable = await reader.list(in: directory)
        let missing = await reader.latestRestorable(in: unusable)
        XCTAssertNil(missing)

        let good = directory.appendingPathComponent("backup good.json")
        try encodedBackup(named: "Work").write(to: good)
        try FileManager.default.setAttributes([.creationDate: Date(timeIntervalSince1970: 1_700_000_000)],
                                              ofItemAtPath: good.path)
        let candidates = await reader.list(in: directory)
        XCTAssertEqual(candidates.last?.url.lastPathComponent, good.lastPathComponent)
        let chosen = await reader.latestRestorable(in: candidates)
        XCTAssertEqual(chosen, candidates.last)
    }

    func testSidebarRechecksUnselectedFilesWhenTheirContentsChange() async throws {
        let dir = try temporaryDirectory()
        let url = dir.appendingPathComponent("backup repaired.json")
        try Data().write(to: url)
        let reader = BackupBrowserReader()
        let wasValid = await reader.isValid(url)
        XCTAssertFalse(wasValid)
        try encodedBackup(named: "Repaired").write(to: url, options: .atomic)
        let repaired = await reader.isValid(url)
        XCTAssertTrue(repaired)
    }
}
