import SwiftUI
#if canImport(ShortcutCycleCore)
import ShortcutCycleCore
#endif

struct BackupFile: Identifiable, Equatable {
    let url: URL
    let displayName: String
    var id: URL { url }
}

/// Loads and validates files outside the UI actor. Only the selected pair
/// stays decoded. Scrolling through a long history does not retain its contents.
actor BackupBrowserReader {
    struct Snapshot {
        let url: URL
        let data: Data
        let export: SettingsExport
    }

    private struct Stamp: Equatable {
        let modified: Date
        let size: Int
        let inode: UInt64

        init?(url: URL) {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let modified = attributes[.modificationDate] as? Date,
                  let size = attributes[.size] as? Int,
                  let inode = attributes[.systemFileNumber] as? UInt64 else { return nil }
            self.modified = modified
            self.size = size
            self.inode = inode
        }
    }

    private var rowValidity: [URL: (stamp: Stamp, valid: Bool)] = [:]
    private var cache: [URL: (stamp: Stamp, snapshot: Snapshot?)] = [:]
    private let readData: (URL) throws -> Data

    init(readData: @escaping (URL) throws -> Data = { try Data(contentsOf: $0) }) {
        self.readData = readData
    }

    func list(in directory: URL) -> [BackupFile] {
        URLCommandFileValidation.sortedBackupFiles(in: directory).map { url in
            let date = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
            return BackupFile(url: url, displayName: date.formatted(date: .abbreviated, time: .standard))
        }
    }

    func latestRestorable(in files: [BackupFile]) async -> BackupFile? {
        for file in files {
            guard !Task.isCancelled else { return nil }
            guard let snapshot = snapshot(at: file.url, retain: false) else { continue }
            let rejection = await MainActor.run {
                snapshot.export.shortcutRejection(validatingWith: ShortcutReservationValidator.makeImportValidator())
            }
            if rejection == nil { return file }
        }
        return nil
    }

    func pair(selected: URL, comparing: URL?) -> (Snapshot?, Snapshot?, BackupDiff?) {
        cache = cache.filter { $0.key == selected || $0.key == comparing }
        let after = snapshot(at: selected, retain: true)
        let before = comparing.flatMap { snapshot(at: $0, retain: true) }
        let diff = before.flatMap { b in after.map { BackupDiff.compute(before: b.export, after: $0.export) } }
        return (after, before, diff)
    }

    func isValid(_ url: URL) -> Bool {
        guard let stamp = Stamp(url: url) else { return false }
        if let row = rowValidity[url], row.stamp == stamp { return row.valid }
        return snapshot(at: url, retain: false) != nil
    }

    func stillMatches(_ reviewed: Snapshot) -> Bool {
        // Re-read on confirmation so even a replacement with matching metadata
        // cannot silently restore data different from the preview.
        if (try? readData(reviewed.url)) == reviewed.data { return true }
        cache[reviewed.url] = nil
        rowValidity[reviewed.url] = nil
        return false
    }

    private func snapshot(at url: URL, retain: Bool) -> Snapshot? {
        guard !Task.isCancelled, let stamp = Stamp(url: url) else { return nil }
        if let cached = cache[url], cached.stamp == stamp { return cached.snapshot }
        let result: Snapshot?
        if let data = try? readData(url), case .success(let export) = SettingsExport.validate(data: data) {
            result = Snapshot(url: url, data: data, export: export)
        } else {
            result = nil
        }
        rowValidity[url] = (stamp, result != nil)
        if retain { cache[url] = (stamp, result) }
        return result
    }
}

/// NSViewRepresentable to anchor the NSSharingServicePicker
struct SharePickerAnchor: NSViewRepresentable {
    let url: URL
    @Binding var isPresented: Bool

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if isPresented {
            DispatchQueue.main.async {
                let picker = NSSharingServicePicker(items: [url])
                picker.delegate = context.coordinator
                picker.show(relativeTo: nsView.bounds, of: nsView, preferredEdge: .minY)
                isPresented = false
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    class Coordinator: NSObject, NSSharingServicePickerDelegate {}
}

struct BackupBrowserView: View {
    @EnvironmentObject var store: GroupStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage("selectedLanguage") private var selectedLanguage = "system"
    @FocusState private var isSidebarFocused: Bool

    @State private var backupFiles: [BackupFile] = []
    @State private var selectedID: URL?
    @State private var comparisonOverride: URL?
    private let initialSelection: URL?
    @State private var preview: BackupBrowserReader.Snapshot?
    @State private var diff: BackupDiff?
    @State private var loadedSelection: Selection?
    @State private var validity: [URL: Bool] = [:]
    @State private var hasLoadedFirstPair = false
    @State private var revision = 0
    @State private var reader: BackupBrowserReader
    @State private var showRestoreConfirmation = false
    @State private var restoreTarget: BackupBrowserReader.Snapshot?
    @State private var fileError: String?
    @State private var showDeleteConfirmation = false
    @State private var showSharePicker = false
    @State private var shortcutRejection: ShortcutAssignmentRejection?

    init(reader: BackupBrowserReader = BackupBrowserReader(), initialSelection: URL? = nil) {
        self.initialSelection = initialSelection
        _reader = State(initialValue: reader)
    }

    private struct Selection: Equatable {
        let selected: URL?
        let comparing: URL?
        let revision: Int
    }

    private var selection: Selection {
        Selection(selected: selectedID, comparing: compareID, revision: revision)
    }

    private var compareID: URL? {
        if let comparisonOverride { return comparisonOverride }
        guard let index = selectedIndex, index + 1 < backupFiles.count else { return nil }
        return backupFiles[index + 1].id
    }

    private var selectedExport: SettingsExport? {
        loadedSelection == selection ? preview?.export : nil
    }

    private var selectedIndex: Int? {
        guard let id = selectedID else { return nil }
        return backupFiles.firstIndex(where: { $0.id == id })
    }

    private var compareIndex: Int? {
        guard let id = compareID else { return nil }
        return backupFiles.firstIndex(where: { $0.id == id })
    }

    private func selectedFile() -> BackupFile? {
        guard let idx = selectedIndex else { return nil }
        return backupFiles[idx]
    }

    private func compareFile() -> BackupFile? {
        guard let idx = compareIndex else { return nil }
        return backupFiles[idx]
    }

    var body: some View {
        VStack(spacing: 0) {
            // Title bar
            HStack {
                Text("Automatic Backups".localized(language: selectedLanguage))
                    .font(.headline)
                Spacer()
                Button("Done".localized(language: selectedLanguage)) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding()

            Divider()

            // Main content
            HSplitView {
                // Left: backup list
                sidebarView
                    .frame(minWidth: 180, idealWidth: 200, maxWidth: 250)

                // Right: preview + diff
                detailView
                    .frame(minWidth: 350, idealWidth: 450)
            }
        }
        .frame(minWidth: 650, minHeight: 450)
        .frame(idealWidth: 700, idealHeight: 500)
        .task {
            isSidebarFocused = true
            let files = await reader.list(in: store.backupDirectory)
            var preferred = files.first { $0.url == initialSelection }
            if store.needsGroupRecovery {
                // Recheck the advertised backup in case it was replaced while Settings was open.
                let candidates = preferred.map { first in [first] + files.filter { $0.id != first.id } } ?? files
                preferred = await reader.latestRestorable(in: candidates)
            }
            guard !Task.isCancelled else { return }
            backupFiles = files
            selectedID = (preferred ?? files.first)?.id
        }
        .task(id: selection) { await loadSelection(selection) }
        .alert("Restore Backup?".localized(language: selectedLanguage), isPresented: $showRestoreConfirmation, presenting: restoreTarget) { target in
            Button("Cancel".localized(language: selectedLanguage), role: .cancel) {}
            Button("Restore".localized(language: selectedLanguage), role: .destructive) {
                Task { await performRestore(target) }
            }
        } message: { _ in
            Text("This will replace all current groups and settings with the selected backup. This action cannot be undone.".localized(language: selectedLanguage))
        }
        .alert("Import Failed".localized(language: selectedLanguage), isPresented: Binding(
            get: { fileError != nil }, set: { if !$0 { fileError = nil } }
        )) { Button("OK".localized(language: selectedLanguage)) {} } message: {
            Text(fileError ?? "")
        }
        .alert("Delete Backup?".localized(language: selectedLanguage), isPresented: $showDeleteConfirmation) {
            Button("Cancel".localized(language: selectedLanguage), role: .cancel) {}
            Button("Delete".localized(language: selectedLanguage), role: .destructive) { performDelete() }
        } message: {
            Text("This backup file will be permanently deleted.".localized(language: selectedLanguage))
        }
        .alert(item: $shortcutRejection) { rejection in
            Alert(
                title: Text(rejection.title { $0.localized(language: selectedLanguage) }),
                message: Text(rejection.message { $0.localized(language: selectedLanguage) }),
                dismissButton: .default(Text("OK".localized(language: selectedLanguage)))
            )
        }
    }

    // MARK: - Sidebar

    @ViewBuilder
    private func sidebarRow(for file: BackupFile) -> some View {
        HStack(spacing: 6) {
            if file.id == compareID {
                Circle()
                    .fill(Color.orange)
                    .frame(width: 6, height: 6)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(file.displayName)
                        .font(.callout.weight(file.id == selectedID ? .semibold : .regular))
                    if validity[file.url] == false {
                        Text("(invalid)".localized(language: selectedLanguage))
                            .font(.caption2)
                            .foregroundColor(.red)
                    }
                }
                .opacity(validity[file.url] == false ? 0.5 : 1.0)
            }
            Spacer()
        }
        .contentShape(Rectangle())
        .highPriorityGesture(TapGesture().onEnded {
            isSidebarFocused = true
            if NSEvent.modifierFlags.contains(.option) {
                if selectedID != file.id { comparisonOverride = file.id }
            } else {
                select(file.id)
                revision += 1
            }
        })
        .task(id: hasLoadedFirstPair) {
            guard hasLoadedFirstPair else { return }
            let valid = await reader.isValid(file.url)
            if !Task.isCancelled { validity[file.url] = valid }
        }
        .tag(file.id)
        .listRowBackground(
            file.id == compareID ? Color.orange.opacity(0.15) : Color.clear
        )
        .listRowSeparator(.visible)
        .listRowInsets(EdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8))
    }

    private var sidebarView: some View {
        VStack(spacing: 0) {
            List(selection: Binding(get: { selectedID }, set: { select($0) })) {
                ForEach(backupFiles) { file in
                    sidebarRow(for: file)
                }
            }
            .listStyle(.sidebar)
            .focused($isSidebarFocused)

            Text("Comparison defaults to the next older backup. Use Changes from to pick a different one.".localized(language: selectedLanguage))
                .font(.caption2)
                .foregroundColor(.secondary)
                .padding(.horizontal, 8)
                .padding(.top, 4)

            Divider()

            HStack {
                Button(action: openBackupFolder) {
                    Label("Open Backup Folder".localized(language: selectedLanguage), systemImage: "folder")
                }
                .buttonStyle(.borderless)

                Spacer()

                Button(role: .destructive, action: { showDeleteConfirmation = true }) {
                    Label("Delete".localized(language: selectedLanguage), systemImage: "trash")
                }
                .buttonStyle(.borderless)
                .disabled(selectedID == nil)
            }
            .padding(8)
        }
    }

    // MARK: - Detail

    private var detailView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let export = selectedExport, let file = selectedFile() {
                    previewSection(export: export, file: file)
                }

                if selectedExport != nil, compareFile() != nil {
                    diffSection(diff: diff)
                }

                if loadedSelection == selection, selectedID != nil, preview == nil {
                    Text("This backup file is invalid or corrupted.".localized(language: selectedLanguage))
                        .foregroundColor(.secondary)
                        .italic()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if selectedID != nil && loadedSelection != selection {
                    ProgressView()
                } else if selectedID == nil {
                    ContentUnavailableView("No Backup Selected".localized(language: selectedLanguage), systemImage: "doc.text", description: Text("Select a backup from the sidebar to preview its contents.".localized(language: selectedLanguage)))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                Spacer()
            }
            .padding()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottomTrailing) {
            if let file = selectedFile(), selectedExport != nil {
                HStack(spacing: 8) {
                    Button {
                        showSharePicker = true
                    } label: {
                        Label("Share".localized(language: selectedLanguage), systemImage: "square.and.arrow.up")
                    }
                    .background(SharePickerAnchor(url: file.url, isPresented: $showSharePicker))

                    Button("Restore".localized(language: selectedLanguage)) {
                        if let rejection = preview?.export.shortcutRejection(validatingWith: ShortcutReservationValidator.makeImportValidator()) {
                            shortcutRejection = rejection
                        } else {
                            restoreTarget = preview
                            showRestoreConfirmation = true
                        }
                    }
                        .buttonStyle(.borderedProminent)
                }
                .padding()
            }
        }
    }

    private func previewSection(export: SettingsExport, file: BackupFile) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\("Preview:".localized(language: selectedLanguage)) \(file.displayName)")
                .font(.title3.weight(.semibold))

            let totalApps = export.groups.reduce(0) { $0 + $1.apps.count }
            Text("\(export.groups.count) Groups · \(totalApps) Apps")
                .foregroundColor(.secondary)

            ForEach(export.groups) { group in
                HStack(spacing: 4) {
                    Text(group.name + ":")
                        .fontWeight(.medium)
                    Text(group.apps.map(\.name).joined(separator: ", "))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                .font(.callout)
            }

            if let settings = export.settings {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Settings".localized(language: selectedLanguage)).font(.caption.weight(.medium)).foregroundColor(.secondary)
                    Text("HUD: \(settings.showHUD ? "on" : "off"), Theme: \(settings.appTheme ?? "system"), Language: \(settings.selectedLanguage ?? "system")")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        }
    }

    private func diffSection(diff: BackupDiff?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()

            HStack {
                Text("Changes from".localized(language: selectedLanguage))
                    .font(.title3.weight(.semibold))
                Picker("", selection: Binding<URL?>(
                    get: { compareID },
                    set: { newID in
                        if newID != selectedID { comparisonOverride = newID }
                    }
                )) {
                    ForEach(backupFiles.filter { $0.id != selectedID }) { file in
                        Text(file.displayName).tag(Optional(file.id))
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 200)
            }

            if let diff {
                comparisonDetails(diff)
            } else {
                Text("This backup file is invalid or corrupted.".localized(language: selectedLanguage))
                    .foregroundColor(.secondary)
            }
        }
    }

    @ViewBuilder
    private func comparisonDetails(_ diff: BackupDiff) -> some View {
        if !diff.hasChanges {
            Text("No changes".localized(language: selectedLanguage))
                .foregroundColor(.secondary)
                .italic()
        }

        // Group diffs
        let changedGroups = diff.groupDiffs.filter { $0.status != .unchanged }
        if !changedGroups.isEmpty {
            Text("Groups".localized(language: selectedLanguage)).font(.caption.weight(.medium)).foregroundColor(.secondary)
            ForEach(changedGroups) { gd in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        statusIcon(gd.status)
                        Text(gd.groupName)
                            .fontWeight(.medium)
                        Text("(\(statusLabel(gd.status)))")
                            .foregroundColor(statusColor(gd.status))
                            .font(.caption)
                    }
                    ForEach(gd.groupChanges) { gc in
                        let oldValue = groupChangeDisplayValue(gc.oldValue, key: gc.key)
                        let newValue = groupChangeDisplayValue(gc.newValue, key: gc.key)
                        HStack(spacing: 4) {
                            Text(gc.key.localized(language: selectedLanguage) + ":")
                                .fontWeight(.medium)
                            Text(oldValue)
                                .foregroundColor(.red)
                                .strikethrough()
                            Text("→")
                            Text(newValue)
                                .foregroundColor(.green)
                        }
                        .font(.caption)
                        .padding(.leading, 20)
                    }
                    let changedApps = gd.appChanges.filter { $0.status != .unchanged }
                    ForEach(changedApps) { ac in
                        HStack(spacing: 4) {
                            statusIcon(ac.status)
                            if ac.status == .modified,
                               let oldAppName = ac.oldAppName,
                               oldAppName != ac.appName {
                                Text(oldAppName)
                                    .foregroundColor(.red)
                                    .strikethrough()
                                Text("→")
                                Text(ac.appName)
                                    .foregroundColor(.green)
                            } else {
                                Text(ac.appName)
                            }
                            Text("(\(statusLabel(ac.status)))")
                                .foregroundColor(statusColor(ac.status))
                                .font(.caption)
                        }
                        .padding(.leading, 20)
                    }
                }
            }
        }

        // Setting diffs
        if !diff.settingChanges.isEmpty {
            Text("Settings".localized(language: selectedLanguage)).font(.caption.weight(.medium)).foregroundColor(.secondary)
            ForEach(diff.settingChanges) { sc in
                HStack(spacing: 4) {
                    Text(sc.key + ":")
                        .fontWeight(.medium)
                    Text(sc.oldValue)
                        .foregroundColor(.red)
                        .strikethrough()
                    Text("→")
                    Text(sc.newValue)
                        .foregroundColor(.green)
                }
                .font(.callout)
            }
        }
    }

    // MARK: - Helpers

    private func statusIcon(_ status: DiffStatus) -> some View {
        switch status {
        case .added:   return Text("+").foregroundColor(.green).fontWeight(.bold)
        case .removed: return Text("−").foregroundColor(.red).fontWeight(.bold)
        case .modified: return Text("~").foregroundColor(.orange).fontWeight(.bold)
        case .unchanged: return Text(" ").fontWeight(.bold)
        }
    }

    private func statusLabel(_ status: DiffStatus) -> String {
        switch status {
        case .added: return "added".localized(language: selectedLanguage)
        case .removed: return "removed".localized(language: selectedLanguage)
        case .modified: return "modified".localized(language: selectedLanguage)
        case .unchanged: return "unchanged".localized(language: selectedLanguage)
        }
    }

    private func statusColor(_ status: DiffStatus) -> Color {
        switch status {
        case .added: return .green
        case .removed: return .red
        case .modified: return .orange
        case .unchanged: return .secondary
        }
    }

    private func groupChangeDisplayValue(_ value: String, key: String) -> String {
        if key == "Keyboard Shortcut", value == "none" {
            return "No shortcut".localized(language: selectedLanguage)
        }
        return value
    }

    // MARK: - Data Loading

    private func select(_ url: URL?) {
        comparisonOverride = nil
        selectedID = url
    }

    private func loadSelection(_ requested: Selection) async {
        guard let selected = requested.selected else { return }
        let (after, before, comparison) = await reader.pair(selected: selected, comparing: requested.comparing)
        guard !Task.isCancelled, selection == requested else { return }
        preview = after
        diff = comparison
        validity[selected] = after != nil
        if let url = requested.comparing { validity[url] = before != nil }
        loadedSelection = requested
        hasLoadedFirstPair = true
    }

    // MARK: - Actions

    private func openBackupFolder() {
        NSWorkspace.shared.open(store.backupDirectory)
    }

    private func performRestore(_ target: BackupBrowserReader.Snapshot) async {
        let matches = await reader.stillMatches(target)
        guard selectedID == target.url else { return }
        guard matches else {
            revision += 1
            fileError = "The backup changed. Review it again before restoring.".localized(language: selectedLanguage)
            return
        }
        let export = target.export
        switch store.applyImport(
            export,
            validatingShortcutsWith: ShortcutReservationValidator.makeImportValidator()
        ) {
        case .applied:
            dismiss()
        case .rejected(let rejection):
            shortcutRejection = rejection
        case .invalidVersion:
            revision += 1
        case .recoveryPreservationFailed(let reason):
            fileError = reason
        }
    }

    private func performDelete() {
        guard let idx = selectedIndex else { return }
        let file = backupFiles[idx]
        do {
            try FileManager.default.removeItem(at: file.url)
            backupFiles.remove(at: idx)
            validity[file.url] = nil
            select(backupFiles.isEmpty ? nil : backupFiles[min(idx, backupFiles.count - 1)].id)
        } catch {
            fileError = error.localizedDescription
        }
    }
}
