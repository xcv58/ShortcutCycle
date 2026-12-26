#if DEBUG
import SwiftUI

struct ScreenshotSettingsWindowChrome<Content: View>: View {
    let selectedLanguage: String
    let selectedTab: ScreenshotSettingsTabsView.Tab
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                ScreenshotSettingsTabsView(selectedLanguage: selectedLanguage, selectedTab: selectedTab)
                Spacer()
            }
            .frame(height: 42)
            .background(Color(nsColor: .windowBackgroundColor))

            Divider()

            content()
        }
    }
}

struct ScreenshotSettingsTabsView: View {
    enum Tab {
        case groups
        case general
    }

    let selectedLanguage: String
    let selectedTab: Tab

    var body: some View {
        HStack(spacing: 4) {
            tab("Groups".localized(language: selectedLanguage), isSelected: selectedTab == .groups)
            tab("General".localized(language: selectedLanguage), isSelected: selectedTab == .general)
        }
        .padding(4)
        .background(
            Capsule(style: .continuous)
                .fill(Color.secondary.opacity(0.12))
        )
    }

    private func tab(_ title: String, isSelected: Bool) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(isSelected ? .primary : .secondary)
            .padding(.horizontal, 18)
            .padding(.vertical, 6)
            .background(
                Capsule(style: .continuous)
                    .fill(isSelected ? Color(nsColor: .controlBackgroundColor) : .clear)
            )
    }
}
#endif
