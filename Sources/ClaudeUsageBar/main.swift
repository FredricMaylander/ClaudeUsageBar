import AppKit
import SwiftUI

// Pure AppKit entry point — no SwiftUI App protocol, no MenuBarExtra.
// NSStatusItem is created and owned directly; it cannot silently vanish.

let app = NSApplication.shared
let delegate = AppDelegateTrampoline()
app.delegate = delegate
app.run()

// Thin non-isolated wrapper that forwards to the @MainActor setup.
// Top-level code is nonisolated, so we defer ViewModel creation to
// applicationDidFinishLaunching (which runs on the main thread).
final class AppDelegateTrampoline: NSObject, NSApplicationDelegate {
    private var controller: StatusBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        controller = StatusBarController()
    }
}

// MARK: - StatusBarController

@MainActor
final class StatusBarController: NSObject {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var viewModel: UsageViewModel!

    override init() {
        viewModel = UsageViewModel()
        super.init()

        // --- Status bar item ---
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

        if let button = statusItem.button {
            button.image = ClaudeIcon.menuBarIcon
            button.imagePosition = .imageLeading
            updateButtonTitle()
            button.action = #selector(togglePopover(_:))
            button.target = self
        }

        // --- Popover ---
        popover = NSPopover()
        popover.contentSize = NSSize(width: 300, height: 420)
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(
            rootView: PopoverView(viewModel: viewModel)
        )

        // Keep the button title in sync with the view model.
        viewModel.onLabelChange = { [weak self] _ in
            self?.updateButtonTitle()
        }
    }

    private func updateButtonTitle() {
        guard let button = statusItem.button else { return }
        let label = viewModel.shortLabel
        let attr = NSAttributedString(
            string: label,
            attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular),
                .baselineOffset: 0.5
            ]
        )
        button.attributedTitle = attr
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}
