import SwiftUI

@main
struct ClaudeUsageBarApp: App {
    @StateObject private var viewModel = UsageViewModel()

    var body: some Scene {
        MenuBarExtra {
            PopoverView(viewModel: viewModel)
        } label: {
            MenuBarLabelView(viewModel: viewModel)
        }
        .menuBarExtraStyle(.window)
    }
}

/// The view shown in the top menu bar itself.
struct MenuBarLabelView: View {
    @ObservedObject var viewModel: UsageViewModel

    var body: some View {
        // MenuBarExtra's label only accepts Image + Text reliably.
        // We render a compact "icon + percent" string, with the icon drawn
        // programmatically by ClaudeIcon so no external assets are needed.
        HStack(spacing: 3) {
            Image(nsImage: ClaudeIcon.menuBarIcon)
            Text(viewModel.shortLabel)
        }
    }
}
