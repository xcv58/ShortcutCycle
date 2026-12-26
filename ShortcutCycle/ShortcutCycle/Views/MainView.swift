
import SwiftUI
#if canImport(ShortcutCycleCore)
import ShortcutCycleCore
#endif


// MARK: - Main View

struct MainView: View {
    var notificationCenter: NotificationCenter = .default
    @EnvironmentObject var store: GroupStore
    @AppStorage("selectedLanguage") private var selectedLanguage = "system"
    @AppStorage("appTheme") private var appTheme: AppTheme = .system
    @EnvironmentObject var localeObserver: LocaleObserver
    @State private var selectedTab = URLSettingsTab.groups.rawValue
    @State private var groupPendingDeletion: AppGroup?
    @State private var showRecoveryBackups = false
    @State private var confirmDefaultGroups = false
    @State private var latestRecoveryBackup: BackupFile?
    @State private var recoveryError: String?
    @AppStorage(WelcomeExperiencePolicy.hasDismissedWelcomeKey) private var hasDismissedWelcome = false

    var body: some View {
        VStack(spacing: 0) {
            if store.needsGroupRecovery {
                recoveryOptions
            } else if WelcomeExperiencePolicy.shouldShowBanner(hasDismissedWelcome: hasDismissedWelcome) {
                WelcomeBannerView(selectedLanguage: selectedLanguage) {
                    hasDismissedWelcome = true
                }
                .padding([.horizontal, .top])
            }

            TabView(selection: $selectedTab) {
                GroupSettingsView()
                    .disabled(store.needsGroupRecovery)
                    .tabItem {
                        Label("Groups".localized(language: selectedLanguage), systemImage: "square.grid.2x2")
                    }
                    .tag(URLSettingsTab.groups.rawValue)

                GeneralSettingsView()
                    .tabItem {
                        Label("General".localized(language: selectedLanguage), systemImage: "gear")
                    }
                    .tag(URLSettingsTab.general.rawValue)
            }
        }
        .focusedSceneValue(\.selectedTab, $selectedTab)
        .background(SettingsWindowObserver())
        .onAppear {
            if let pendingTab = ShortcutCycleURLNavigationState.consumePendingSettingsTab() {
                selectedTab = pendingTab.rawValue
            }
        }
        .onReceive(notificationCenter.publisher(for: .deleteGroupRequested)) { _ in
            // The menu bar can change the selection while the confirmation is open.
            guard groupPendingDeletion == nil else { return }
            groupPendingDeletion = store.selectedGroup
        }
        .onReceive(notificationCenter.publisher(for: .settingsTabRequested)) { notification in
            guard let raw = notification.object as? String,
                  let tab = URLSettingsTab(rawValue: raw) else {
                return
            }
            selectedTab = tab.rawValue
            ShortcutCycleURLNavigationState.markSettingsTabHandled(tab)
        }
        .confirmationDialog(
            "Delete '\(groupPendingDeletion?.name ?? "")'?",
            isPresented: Binding(
                get: { groupPendingDeletion != nil },
                set: { if !$0 { groupPendingDeletion = nil } }
            ),
            presenting: groupPendingDeletion
        ) { target in
            Button("Delete".localized(language: selectedLanguage), role: .destructive) {
                guard let group = store.groups.first(where: { $0.id == target.id }) else { return }
                store.deleteGroup(group)
            }
            Button("Cancel".localized(language: selectedLanguage), role: .cancel) {}
        } message: { _ in
            Text("This action cannot be undone.".localized(language: selectedLanguage))
        }
        // Let macOS style the native tabs and toolbar, including Liquid Glass
        // on supported systems. Each settings page owns its solid content surface.
        .preferredColorScheme(appTheme.colorScheme)
        .background(WindowAppearanceApplier(colorScheme: appTheme.colorScheme))
        .frame(minWidth: 720, minHeight: 460)
        .environment(\.locale, LanguageManager.shared.locale)
        .id("\(selectedLanguage)-\(localeObserver.id)") // Force full redraw when language or system locale changes
    }

    private var recoveryOptions: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Recover your groups".localized(language: selectedLanguage), systemImage: "exclamationmark.triangle")
                .font(.headline)
            Text("Your saved groups could not be read. Choose a backup or start with the default groups.".localized(language: selectedLanguage))
            if let latestRecoveryBackup {
                Text(String(format: "Latest backup: %@".localized(language: selectedLanguage),
                            latestRecoveryBackup.displayName))
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button("View Backups...".localized(language: selectedLanguage)) { showRecoveryBackups = true }
                Button("Use Default Groups".localized(language: selectedLanguage)) { confirmDefaultGroups = true }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .task(id: showRecoveryBackups) {
            guard !showRecoveryBackups else { return }
            let reader = BackupBrowserReader()
            let files = await reader.list(in: store.backupDirectory)
            let latest = await reader.latestRestorable(in: files)
            if !Task.isCancelled { latestRecoveryBackup = latest }
        }
        .sheet(isPresented: $showRecoveryBackups) {
            BackupBrowserView(initialSelection: latestRecoveryBackup?.url).environmentObject(store)
        }
        .confirmationDialog("Start with the default groups?".localized(language: selectedLanguage), isPresented: $confirmDefaultGroups) {
            Button("Use Default Groups".localized(language: selectedLanguage), role: .destructive) {
                do { try store.recoverWithDefaultGroups() }
                catch { recoveryError = error.localizedDescription }
            }
            Button("Cancel".localized(language: selectedLanguage), role: .cancel) {}
        }
        .alert("Import Failed".localized(language: selectedLanguage), isPresented: Binding(
            get: { recoveryError != nil }, set: { if !$0 { recoveryError = nil } }
        )) {
            Button("OK".localized(language: selectedLanguage)) {}
        } message: {
            Text(recoveryError ?? "")
        }
    }
}

#Preview {
    MainView()
        .environmentObject(GroupStore.shared)
        .environmentObject(LocaleObserver())
}
