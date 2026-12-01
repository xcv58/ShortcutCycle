import AppKit
import Combine
import ServiceManagement
import SwiftUI

/// Reflects the system login item and changes its registration only on user request.
@MainActor
final class LaunchAtLoginManager: ObservableObject {
    static let shared = LaunchAtLoginManager()

    @Published private(set) var status: SMAppService.Status
    var isEnabled: Bool { status == .enabled }

    private let readStatus: () -> SMAppService.Status
    private let writeStatus: (Bool) throws -> Void
    private var activationObserver: AnyCancellable?

    #if DEBUG
    private var screenshotOverride: Bool?
    #endif

    init(
        readStatus: @escaping () -> SMAppService.Status = { SMAppService.mainApp.status },
        writeStatus: @escaping (Bool) throws -> Void = { enabled in
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        },
        notificationCenter: NotificationCenter = .default
    ) {
        self.readStatus = readStatus
        self.writeStatus = writeStatus
        self.status = readStatus()
        activationObserver = notificationCenter.publisher(for: NSApplication.didBecomeActiveNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshStatus() }
    }

    var enabledBinding: Binding<Bool> {
        Binding(get: { self.isEnabled }, set: { self.setEnabled($0) })
    }

    func setEnabled(_ enabled: Bool) {
        #if DEBUG
        guard screenshotOverride == nil else { return }
        #endif
        let current = readStatus()
        // Approval controls eligibility to run; a pending service is already registered.
        let isRegistered = current == .enabled || current == .requiresApproval
        if isRegistered != enabled {
            do {
                try writeStatus(enabled)
            } catch {
                print("Failed to update login item: \(error)")
            }
        }
        refreshStatus()
    }

    func refreshStatus() {
        #if DEBUG
        let current = screenshotOverride.map { $0 ? SMAppService.Status.enabled : .notRegistered } ?? readStatus()
        #else
        let current = readStatus()
        #endif
        if status != current {
            status = current
        }
    }

    #if DEBUG
    static func setScreenshotOverride(isEnabled: Bool?) {
        shared.screenshotOverride = isEnabled
        shared.refreshStatus()
    }
    #endif
}
