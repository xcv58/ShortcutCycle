import SwiftUI
#if canImport(ShortcutCycleCore)
import ShortcutCycleCore
#endif
import KeyboardShortcuts

/// Shared widths keep the header and rows aligned even without a shortcut.
enum MenuBarLayout {
    static let width: CGFloat = 384
    static let runningWidth: CGFloat = 68
    static let shortcutWidth: CGFloat = 68
    static let toggleWidth: CGFloat = 42
    static let rowHeight: CGFloat = 40

    // MenuBarExtra sizes its window on the first layout pass, before a
    // ScrollView can report its content height. Give it an exact size up front.
    static func listHeight(groupCount: Int) -> CGFloat {
        groupCount == 0 ? 52 : CGFloat(min(groupCount, 10)) * rowHeight
    }
}

struct MenuBarGroupSummary {
    let preview: ArraySlice<AppItem>
    let running: Int
    let total: Int

    init(group: AppGroup, runningBundleIDs: Set<String>) {
        // Keep the user's order, independent of the HUD's recent-app order.
        preview = group.apps.prefix(2)
        total = group.apps.count
        running = group.apps.reduce(into: 0) { count, app in
            if runningBundleIDs.contains(app.bundleIdentifier) { count += 1 }
        }
    }

    var fraction: String {
        total == 0 ? "—" : "\(running)/\(total)"
    }

    func description(language: String) -> String {
        guard total > 0 else { return "No apps in this group yet.".localized(language: language) }
        return String(format: "%ld of %ld running".localized(language: language), running, total)
    }
}

/// Menu bar popover view showing quick access to groups
struct MenuBarView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @EnvironmentObject var store: GroupStore
    @StateObject private var launchAtLogin = LaunchAtLoginManager.shared
    @ObservedObject private var appDistribution = AppDistributionMonitor.shared
    @AppStorage("appTheme") private var appTheme: AppTheme = .system
    @AppStorage(WelcomeExperiencePolicy.hasDismissedWelcomeKey) private var hasDismissedWelcome = false

    var selectedLanguage: String = "system"
    #if DEBUG
    var screenshotHighlightedGroupID: UUID? = nil
    var screenshotRunningBundleIDs: Set<String>? = nil
    var screenshotLaunchAtLogin: Bool? = nil
    var screenshotThemeOverride: AppTheme? = nil
    #endif
    
    var openSettings: @MainActor (URLSettingsTab?) -> Void = ShortcutCycleURLRouter.openSettingsFromOutsideView
    @State private var runningBundleIDs = Set<String>()

    private var effectiveTheme: AppTheme {
        #if DEBUG
        screenshotThemeOverride ?? appTheme
        #else
        appTheme
        #endif
    }

    private var launchAtLoginBinding: Binding<Bool> {
        #if DEBUG
        if let screenshotLaunchAtLogin {
            return .constant(screenshotLaunchAtLogin)
        }
        #endif

        return launchAtLogin.enabledBinding
    }
    
    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            groupList
                .padding(.vertical, 4)
            Divider()
            preferences
                .padding(.vertical, 4)
            Divider()
            actions
                .padding(.top, 4)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .frame(width: MenuBarLayout.width)
        .background(VisualEffectView(material: .popover, blendingMode: .behindWindow))
        .background(WindowAppearanceApplier(colorScheme: effectiveTheme.colorScheme))
        .preferredColorScheme(effectiveTheme.colorScheme)
        .onAppear {
            launchAtLogin.refreshStatus()
            refreshRunningBundleIDs()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in
            refreshRunningBundleIDs()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in
            refreshRunningBundleIDs()
        }
    }

    private var header: some View {
        HStack(spacing: 0) {
            if Bundle.main.bundleURL.pathExtension == "app",
               let icon = NSImage(named: NSImage.applicationIconName) {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 28, height: 28)
                    .padding(.trailing, 6)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(appDistribution.channel.applicationName)
                    .font(.headline)
                if appDistribution.shouldShowStatus, let titleKey = appDistribution.channel.titleKey {
                    Text(titleKey.localized(language: selectedLanguage))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(appDistribution.channel.usesWarningColor ? Color.orange : Color.accentColor)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            if !store.groups.isEmpty {
                Text("Running".localized(language: selectedLanguage))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(width: MenuBarLayout.runningWidth)
                    .padding(.trailing, MenuBarLayout.shortcutWidth + MenuBarLayout.toggleWidth)
            }
        }
        .padding(.leading, 6)
        .frame(minHeight: 40)
    }

    @ViewBuilder
    private var groupList: some View {
        if store.groups.isEmpty {
            Text("No groups created yet".localized(language: selectedLanguage))
                .foregroundStyle(.secondary)
                .frame(height: MenuBarLayout.listHeight(groupCount: 0))
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(store.groups) { group in
                        MenuBarGroupRow(
                            group: group,
                            summary: MenuBarGroupSummary(group: group, runningBundleIDs: runningBundleIDs),
                            selectedLanguage: selectedLanguage,
                            highlighted: isHighlighted(group)
                        ) {
                            store.selectedGroupId = group.id
                            showSettings(.groups)
                        }
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: MenuBarLayout.listHeight(groupCount: store.groups.count))
        }
    }

    private func isHighlighted(_ group: AppGroup) -> Bool {
        #if DEBUG
        screenshotHighlightedGroupID == group.id
        #else
        false
        #endif
    }

    private var preferences: some View {
        VStack(spacing: 0) {
            HStack {
                Label("Open at Login".localized(language: selectedLanguage), systemImage: "power")
                Spacer()
                MenuBarSwitch(title: "Open at Login".localized(language: selectedLanguage), isOn: launchAtLoginBinding)
            }
            .frame(height: 36)

            HStack {
                Label("Appearance".localized(language: selectedLanguage), systemImage: "circle.lefthalf.filled")
                Spacer()
                Picker("Appearance".localized(language: selectedLanguage), selection: themeBinding) {
                    ForEach(AppTheme.allCases) { theme in
                        let title = theme.displayName.localized(language: selectedLanguage)
                        Image(systemName: theme.icon)
                            .accessibilityLabel(title)
                            .help(title)
                            .tag(theme)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 118)
                .padding(.trailing, 5)
            }
            .frame(height: 36)
        }
        .padding(.leading, 9)
    }

    private var themeBinding: Binding<AppTheme> {
        Binding(get: { effectiveTheme }, set: { theme in
            #if DEBUG
            guard screenshotThemeOverride == nil else { return }
            #endif
            guard appTheme != theme else { return }
            appTheme = theme
            store.configurationDidChange()
        })
    }

    private func showSettings(_ tab: URLSettingsTab?) {
        dismiss()
        openSettings(tab)
    }

    private var actions: some View {
        HStack(spacing: 2) {
            MenuBarButton(title: "Settings...".localized(language: selectedLanguage), icon: "gear") {
                showSettings(nil)
            }
            Spacer(minLength: 0)
            MenuBarButton(title: "Send Feedback...".localized(language: selectedLanguage), icon: "bubble.left", iconOnly: true) {
                dismiss()
                openURL(AppSupportLinks.feedback)
            }
            if WelcomeExperiencePolicy.shouldShowReplayControl(hasDismissedWelcome: hasDismissedWelcome) {
                MenuBarButton(title: "Show welcome again".localized(language: selectedLanguage), icon: "sparkles", iconOnly: true) {
                    WelcomeExperiencePolicy.prepareReplay()
                    showSettings(.groups)
                }
            }
            Divider().frame(height: 16)
                .padding(.horizontal, 4)
            MenuBarButton(title: "Quit".localized(language: selectedLanguage), icon: "power") {
                NSApplication.shared.terminate(nil)
            }
        }
    }

    private func refreshRunningBundleIDs() {
        #if DEBUG
        if let screenshotRunningBundleIDs {
            runningBundleIDs = screenshotRunningBundleIDs
            return
        }
        #endif

        runningBundleIDs = Set(
            NSWorkspace.shared.runningApplications.compactMap { app in
                guard app.activationPolicy == .regular else { return nil }
                return app.bundleIdentifier
            }
        )
    }

}

private struct MenuBarButton: View {
    let title: String
    let icon: String
    var iconOnly = false
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                if !iconOnly { Text(title) }
            }
            .padding(.horizontal, 9)
            .frame(height: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(isHovering ? Color.primary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 8))
        .onHover { isHovering = $0 }
        .accessibilityLabel(title)
        .help(title)
    }
}

private struct MenuBarSwitch: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        Group {
            #if DEBUG
            if ScreenshotMode.usesSyntheticControls {
                ScreenshotAccentSwitch(isOn: isOn, size: .mini)
            } else {
                control
            }
            #else
            control
            #endif
        }
        .frame(width: MenuBarLayout.toggleWidth)
    }

    private var control: some View {
        Toggle(title, isOn: $isOn)
            .toggleStyle(.switch)
            .controlSize(.small)
            .labelsHidden()
            .accessibilityLabel(title)
    }
}

private struct MenuBarGroupRow: View {
    let group: AppGroup
    let summary: MenuBarGroupSummary
    let selectedLanguage: String
    let highlighted: Bool
    let edit: () -> Void
    @EnvironmentObject private var store: GroupStore
    @State private var isHovering = false
    @FocusState private var isFocused: Bool

    var body: some View {
        let editTitle = String(format: "Edit %@".localized(language: selectedLanguage), group.name)
        let shortcut = KeyboardShortcuts.getShortcut(for: group.shortcutName)
        let toggleTitle = (group.isEnabled ? "Disable group" : "Enable group").localized(language: selectedLanguage)
        HStack(spacing: 0) {
            Button(action: edit) {
                HStack(spacing: 0) {
                    icons
                    Text(verbatim: group.name)
                        .fontWeight(.medium)
                        .lineLimit(1)
                        .foregroundStyle(group.isEnabled ? .primary : .secondary)
                        .padding(.leading, 6)
                    Spacer(minLength: 3)
                    Image(systemName: "pencil")
                        .foregroundStyle(Color.accentColor)
                        .opacity(isHovering || isFocused || highlighted ? 1 : 0)
                    Text(verbatim: summary.fraction)
                        .font(.callout.monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .foregroundStyle(.secondary)
                        .frame(width: MenuBarLayout.runningWidth)
                    ZStack {
                        if let shortcut {
                            Text(verbatim: shortcut.description)
                                .font(.callout.weight(.medium))
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 5))
                        }
                    }
                    .frame(width: MenuBarLayout.shortcutWidth)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focused($isFocused)
            .background(isHovering || highlighted ? Color.primary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 8))
            .onHover { isHovering = $0 }
            .help(editTitle)
            .accessibilityLabel(editTitle)
            .accessibilityValue([
                summary.description(language: selectedLanguage),
                shortcut.map(ShortcutDisplayFormatter.formattedShortcut) ?? "No shortcut".localized(language: selectedLanguage)
            ].joined(separator: ", "))

            MenuBarSwitch(title: group.name, isOn: Binding(
                get: { group.isEnabled },
                set: { _ in store.toggleGroupEnabled(group) }
            ))
            .accessibilityHint(toggleTitle)
            .help(toggleTitle)
        }
        .frame(height: MenuBarLayout.rowHeight)
    }

    private var icons: some View {
        ZStack {
            if summary.preview.isEmpty {
                Image(systemName: "square.dashed")
                    .font(.title2)
                    .foregroundStyle(.secondary)
            } else {
                let single = summary.total == 1
                ForEach(summary.preview) { app in
                    let first = summary.preview.first?.id == app.id
                    AppIconThumbnailView(app: app, size: single ? 30 : 25, fallbackFontSize: 18, onIconResolved: nil)
                        .offset(x: single ? 0 : (first ? -6 : 6), y: single ? 0 : (first ? -3 : 3))
                        .zIndex(first ? 1 : 0)
                }
            }
        }
        .frame(width: 44, height: 32)
        .opacity(group.isEnabled ? 1 : 0.55)
        .accessibilityHidden(true)
    }
}

struct VisualEffectView: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode
    
    func makeNSView(context: Context) -> NSVisualEffectView {
        let visualEffectView = NSVisualEffectView()
        visualEffectView.material = material
        visualEffectView.blendingMode = blendingMode
        visualEffectView.state = .active
        return visualEffectView
    }
    
    func updateNSView(_ visualEffectView: NSVisualEffectView, context: Context) {
        visualEffectView.material = material
        visualEffectView.blendingMode = blendingMode
    }
}

#Preview {
    MenuBarView()
        .environmentObject(GroupStore.shared)
}

struct WindowAppearanceApplier: NSViewRepresentable {
    var colorScheme: ColorScheme?
    
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            updateWindowAppearance(for: view)
        }
        return view
    }
    
    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            updateWindowAppearance(for: nsView)
        }
    }
    
    private func updateWindowAppearance(for view: NSView) {
        guard let window = view.window else { return }
        
        if let colorScheme = colorScheme {
            window.appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)
        } else {
            window.appearance = nil // Reset to system
        }
    }
}
