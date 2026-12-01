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
            // Groups list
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
    @State private var showDeleteConfirmation = false
    @State private var isHovering = false
    @AppStorage("selectedLanguage") private var selectedLanguage = "system"
    
    var body: some View {
        HStack(spacing: 6) {
            // Enable/Disable toggle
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
            
            // Group icon
            Image(systemName: "folder.fill")
                .foregroundStyle(
                    isSelected ? AnyShapeStyle(.primary)
                        : group.isEnabled ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary)
                )
            
            VStack(alignment: .leading, spacing: 2) {
                Text(group.name)
                    .fontWeight(.medium)
                    .foregroundColor(group.isEnabled ? .primary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                
                if let shortcutString = group.shortcutDisplayString {
                    Text(shortcutString)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(SettingsChromePalette.chipFill(for: colorScheme))
                        .cornerRadius(4)
                        .lineLimit(1)
                } else {
                    Text("No shortcut".localized(language: selectedLanguage))
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }
            .layoutPriority(1) // Prioritize text visibility
            
            Spacer(minLength: 0)
            
            // App count badge
            Text("\(group.apps.count)")
                .font(colorScheme == .dark ? .caption.weight(.semibold) : .caption)
                .foregroundStyle(colorScheme == .dark ? AnyShapeStyle(.secondary) : AnyShapeStyle(.white))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Capsule().fill(SettingsChromePalette.badgeFill(for: colorScheme)))
                .layoutPriority(1)
            
            // Delete button (Visible only on hover)
            if isHovering {
                Button(action: { showDeleteConfirmation = true }) {
                    Image(systemName: "trash")
                        .foregroundColor(.red.opacity(0.7))
                }
                .buttonStyle(.plain)
                .help("Delete group".localized(language: selectedLanguage))
                .transition(.opacity)
            }
        }
        .padding(.vertical, 4)
        .opacity(group.isEnabled ? 1.0 : 0.6)
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.2)) {
                isHovering = hovering
            }
        }
        .accessibilityActions {
            Button(deleteActionLabel) {
                showDeleteConfirmation = true
            }
        }
        .contextMenu {
            Button(deleteActionLabel, systemImage: "trash", role: .destructive) {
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

    private var deleteActionLabel: String {
        "\("Delete group".localized(language: selectedLanguage)): \(group.name)"
    }
}

#Preview {
    GroupListView(selection: .constant(GroupStore.shared.selectedGroupId))
        .environmentObject(GroupStore.shared)
        .frame(width: 250, height: 400)
}
