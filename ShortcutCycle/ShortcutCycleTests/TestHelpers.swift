import AppKit
import KeyboardShortcuts
import ObjectiveC
import XCTest

// MARK: - Shared Test Helpers

/// A testable NSWindow subclass that stubs `isVisible` and `isOnActiveSpace`
/// without depending on actual window-server state.
@MainActor
final class MockWindow: NSWindow {
    private let mockIsVisible: Bool
    private let mockIsOnActiveSpace: Bool
    private let mockIsKeyWindow: Bool
    private let mockIsMainWindow: Bool
    private let mockAttachedSheet: NSWindow?

    init(
        identifier: NSUserInterfaceItemIdentifier?,
        isVisible: Bool,
        isOnActiveSpace: Bool,
        isKeyWindow: Bool = false,
        isMainWindow: Bool = false,
        attachedSheet: NSWindow? = nil
    ) {
        self.mockIsVisible = isVisible
        self.mockIsOnActiveSpace = isOnActiveSpace
        self.mockIsKeyWindow = isKeyWindow
        self.mockIsMainWindow = isMainWindow
        self.mockAttachedSheet = attachedSheet
        super.init(
            contentRect: .zero,
            styleMask: [],
            backing: .buffered,
            defer: false
        )
        self.identifier = identifier
    }

    override var isVisible: Bool {
        mockIsVisible
    }

    override var isOnActiveSpace: Bool {
        mockIsOnActiveSpace
    }

    override var isKeyWindow: Bool {
        mockIsKeyWindow
    }

    override var isMainWindow: Bool {
        mockIsMainWindow
    }

    override var attachedSheet: NSWindow? {
        mockAttachedSheet
    }
}

/// KeyboardShortcuts always uses UserDefaults.standard, including when a store
/// receives a test suite. Keep imports from resetting an Xcode host's real
/// shortcuts, and restore Carbon bindings if a fixture reused the same chord.
@MainActor
class IsolatedShortcutDefaultsTestCase: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        let restoreHost = try isolateShortcutDefaults()
        addTeardownBlock { @MainActor in restoreHost() }
    }

    func isolateShortcutDefaults() throws -> () -> Void {
        let suite = "ShortcutCycleTests.Shortcuts." + UUID().uuidString
        let isolated = try XCTUnwrap(UserDefaults(suiteName: suite))
        let getter = try XCTUnwrap(class_getClassMethod(UserDefaults.self, NSSelectorFromString("standardUserDefaults")))
        let prefix = "KeyboardShortcuts_"
        let hostNames = UserDefaults.standard.dictionaryRepresentation().keys
            .filter { $0.hasPrefix(prefix) }
            .map { KeyboardShortcuts.Name(String($0.dropFirst(prefix.count))) }
        let wasEnabled = KeyboardShortcuts.isEnabled
        KeyboardShortcuts.isEnabled = true
        let activeNames = hostNames.filter { KeyboardShortcuts.isEnabled(for: $0) }
        KeyboardShortcuts.isEnabled = false

        let block: @convention(block) (AnyObject) -> UserDefaults = { _ in isolated }
        let substitute = imp_implementationWithBlock(block)
        let original = method_setImplementation(getter, substitute)
        let restoreHost = {
            if UserDefaults.standard === isolated {
                KeyboardShortcuts.resetAll()
            }
            method_setImplementation(getter, original)
            imp_removeBlock(substitute)
            isolated.removePersistentDomain(forName: suite)
            KeyboardShortcuts.enable(activeNames)
            KeyboardShortcuts.isEnabled = wasEnabled
        }
        // Fail closed if a future Foundation implementation bypasses the override.
        guard UserDefaults.standard === isolated else {
            restoreHost()
            throw CocoaError(.featureUnsupported)
        }
        return restoreHost
    }
}
