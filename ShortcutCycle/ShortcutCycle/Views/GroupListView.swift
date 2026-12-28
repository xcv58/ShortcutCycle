import SwiftUI
#if canImport(ShortcutCycleCore)
import ShortcutCycleCore
#endif
import KeyboardShortcuts

/// Sidebar view showing the list of all groups
struct GroupListView: View {
    @EnvironmentObject var store: GroupStore
    @Environment(\.colorScheme) private var colorScheme
    let selection: Binding<UUID?>
    @State private var newGroupName = ""
    @State private var groupToRename: AppGroup?
    @State private var renameText = ""
    @AppStorage("selectedLanguage") private var selectedLanguage = "system"
    @FocusState private var isInputFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            // Group commands can change the selection without giving the list keyboard focus.
            ScrollViewReader { proxy in
                List(selection: selection) {
                    ForEach(store.groups) { group in
                        GroupRowView(group: group, isSelected: selection.wrappedValue == group.id)
                            .tag(group.id)
                            .contextMenu {
                                Button("Rename".localized(language: selectedLanguage)) {
                                    groupToRename = group
                                    renameText = group.name
                                }

                                Button("Delete".localized(language: selectedLanguage), role: .destructive) {
                                    store.deleteGroup(group)
                                }
                            }
                    }
                    .onMove { indices, newOffset in
                        store.moveGroups(from: indices, to: newOffset)
                    }
                }
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
                .background(SettingsChromePalette.sidebarBackground(for: colorScheme))
                .id(selectedLanguage) // Force redraw of list and context menus when language changes
                .task(id: selection.wrappedValue) {
                    // Let the list lay out its rows before revealing the latest selection.
                    await Task.yield()
                    guard !Task.isCancelled, let id = selection.wrappedValue else { return }
                    proxy.scrollTo(id)
                }
            }

            Divider()

            // Add group button
            if store.isAddingGroup {
                HStack {
                    TextField("Enter group name".localized(language: selectedLanguage), text: $newGroupName)
                        .textFieldStyle(.roundedBorder)
                        .focused($isInputFocused)
                        .onSubmit {
                            addGroup()
                        }
                        .onAppear {
                            // Delay focus to ensure sidebar layout completes first
                            // (prevents sidebar close button from stealing focus on tab switch)
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                                isInputFocused = true
                            }
                        }

                    Button(action: addGroup) {
                        Image(systemName: "checkmark")
                    }
                    .disabled(newGroupName.isEmpty)

                    Button(action: cancelAdd) {
                        Image(systemName: "xmark")
                    }
                }
                .padding(8)
            } else {
                Button(action: { store.isAddingGroup = true }) {
                    HStack {
                        Label("Add Group".localized(language: selectedLanguage), systemImage: "plus")
                        Spacer()
                    }
                    .padding(8) // Increase hit area
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .background(SettingsChromePalette.sidebarBackground(for: colorScheme))
        .alert("Rename Group".localized(language: selectedLanguage), isPresented: Binding(
            get: { groupToRename != nil },
            set: { if !$0 { groupToRename = nil } }
        )) {
            TextField("Name".localized(language: selectedLanguage), text: $renameText)
            Button("Rename".localized(language: selectedLanguage)) {
                if let group = groupToRename, !renameText.isEmpty {
                    store.renameGroup(group, newName: renameText)
                }
                groupToRename = nil
            }

            Button("Cancel".localized(language: selectedLanguage), role: .cancel) {
                groupToRename = nil
            }
        }
    }
    
    private func addGroup() {
        guard !newGroupName.isEmpty else { return }
        _ = store.addGroup(name: newGroupName)
        newGroupName = ""
        store.isAddingGroup = false
    }

    private func cancelAdd() {
        newGroupName = ""
        store.isAddingGroup = false
    }
}

/// A single row in the groups list
struct GroupRowView: View {
    let group: AppGroup
    let isSelected: Bool
    @EnvironmentObject var store: GroupStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var showDeleteConfirmation = false
    @AppStorage("selectedLanguage") private var selectedLanguage = "system"

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "folder.fill")
                .foregroundStyle(isSelected ? Color.primary : group.isEnabled ? Color.accentColor : Color.secondary)
                .frame(width: 18)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: group.name)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(group.name)

                GroupSidebarDetails(
                    shortcut: KeyboardShortcuts.getShortcut(for: group.shortcutName),
                    appCount: group.apps.count,
                    language: selectedLanguage
                )
                .foregroundStyle(.primary.opacity(detailOpacity))
            }
            .opacity(group.isEnabled || isSelected || contrast == .increased ? 1 : 0.75)
            .frame(maxWidth: .infinity, alignment: .leading)

            groupSwitch
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .accessibilityActions {
            Button(deleteActionLabel) {
                showDeleteConfirmation = true
            }
        }
        .confirmationDialog("Delete '\(group.name)'?", isPresented: $showDeleteConfirmation) {
            Button("Delete".localized(language: selectedLanguage), role: .destructive) {
                store.deleteGroup(group)
            }
            Button("Cancel".localized(language: selectedLanguage), role: .cancel) {}
        } message: {
            Text("This action cannot be undone.".localized(language: selectedLanguage))
        }
    }

    private var detailOpacity: Double {
        if contrast == .increased || !group.isEnabled { return 1 }
        return isSelected || colorScheme == .dark ? 0.9 : 0.74
    }

    private var groupSwitch: some View {
        Toggle("", isOn: Binding(
            get: { group.isEnabled },
            set: { _ in
                store.toggleGroupEnabled(group)
            }
        ))
        .toggleStyle(.switch)
        .controlSize(.mini)
        .labelsHidden()
        .overlay {
            if isSelected {
                Capsule()
                    .strokeBorder(.primary.opacity(0.65), lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
        .accessibilityLabel(group.name)
        .accessibilityHint(
            group.isEnabled
                ? "Disable group".localized(language: selectedLanguage)
                : "Enable group".localized(language: selectedLanguage)
        )
        .help(group.isEnabled ? "Disable group".localized(language: selectedLanguage) : "Enable group".localized(language: selectedLanguage))
    }

    private var deleteActionLabel: String {
        "\("Delete group".localized(language: selectedLanguage)): \(group.name)"
    }
}

struct GroupSidebarDetails: View {
    let shortcut: KeyboardShortcuts.Shortcut?
    let appCount: Int
    let language: String

    private let fontSize: CGFloat = 11
    private let spacing: CGFloat = 5
    private let keyPadding: CGFloat = 4

    private var noShortcut: String {
        "No shortcut".localized(language: language)
    }

    private var countLabel: String {
        String.localizedAppCount(appCount, language: language)
    }

    var fullDescription: String {
        let keys = shortcut.map(ShortcutDisplayFormatter.formattedShortcut) ?? noShortcut
        return "\(keys), \(countLabel)"
    }

    // ViewThatFits beside an NSSwitch in a sidebar row can re-enter SwiftUI's
    // accessibility layout during a toggle. Keep a single set of text views.
    func labels(fitting width: CGFloat) -> (keys: String, count: String) {
        func measure(_ text: String, weight: NSFont.Weight = .regular) -> CGFloat {
            let font = NSFont.systemFont(ofSize: fontSize, weight: weight)
            return ceil((text as NSString).size(withAttributes: [.font: font]).width)
        }

        let count = countLabel
        let available = width - 2 * spacing - measure("·") - measure(count)
        guard let shortcut else {
            return (noShortcut, measure(noShortcut) <= available ? count : String(appCount))
        }
        let full = shortcut.description
        let keyWidth = available - 2 * keyPadding
        if measure(full, weight: .medium) <= keyWidth { return (full, count) }
        let compact = shortcut.compactGroupLabel
        return (compact, measure(compact, weight: .medium) <= keyWidth ? count : String(appCount))
    }

    var body: some View {
        GeometryReader { geometry in
            let labels = labels(fitting: geometry.size.width)
            HStack(spacing: spacing) {
                if shortcut != nil {
                    Text(verbatim: labels.keys)
                        .fontWeight(.medium)
                        .padding(.horizontal, keyPadding)
                        .padding(.vertical, 1)
                        .background(.primary.opacity(0.085), in: RoundedRectangle(cornerRadius: 4))
                } else {
                    Text(verbatim: labels.keys)
                }
                Text("·")
                Text(verbatim: labels.count)
                    .fixedSize()
            }
            .frame(height: geometry.size.height)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .font(.system(size: fontSize))
        .frame(height: 16)
        .accessibilityRepresentation { Text(verbatim: fullDescription) }
        .help(fullDescription)
    }
}

#Preview {
    GroupListView(selection: .constant(GroupStore.shared.selectedGroupId))
        .environmentObject(GroupStore.shared)
        .frame(width: 250, height: 400)
}
