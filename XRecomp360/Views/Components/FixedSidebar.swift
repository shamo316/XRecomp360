import AppKit
import SwiftUI

extension View {
    /// Keeps the sidebar visible. SwiftUI can only take the button away: dragging the divider, or a window that was saved with
    /// a hidden sidebar, would still leave the app without one and without a way back.
    func alwaysVisibleSidebar() -> some View {
        toolbar(removing: .sidebarToggle)
            // Without any item the window would lose its toolbar, and with it the two lines of the title and the shape of the sidebar.
            .toolbar { ToolbarItem(placement: .primaryAction) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) }.withoutGlass() }
            .background(SidebarLock())
    }
}

private extension ToolbarContent {
    @ToolbarContentBuilder func withoutGlass() -> some ToolbarContent {
        if #available(macOS 26, *) { sharedBackgroundVisibility(.hidden) } else { self }
    }
}

private struct SidebarLock: NSViewRepresentable {
    func makeNSView(context: Context) -> LockView { LockView() }
    func updateNSView(_ view: LockView, context: Context) { view.lock() }

    final class LockView: NSView {
        private var observations: [NSKeyValueObservation] = []
        private weak var item: NSSplitViewItem?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            lock()
        }

        override func layout() {
            super.layout()
            lock()
        }

        func lock() {
            guard window != nil, let found = sidebarItem() else { return }
            if found !== item {
                item = found
                // SwiftUI sets these again on its own.
                let again: @Sendable () -> Void = { [weak self] in Task { @MainActor in self?.apply() } }
                observations = [found.observe(\.canCollapse) { _, _ in again() }, found.observe(\.isCollapsed) { _, _ in again() }]
            }
            apply()
        }

        private func apply() {
            guard let item else { return }
            if item.canCollapse { item.canCollapse = false }
            if item.isCollapsed { item.isCollapsed = false }
        }

        private func sidebarItem() -> NSSplitViewItem? {
            var view = superview
            while let current = view {
                if let split = current as? NSSplitView, let controller = split.delegate as? NSSplitViewController {
                    return controller.splitViewItems.first { $0.behavior == .sidebar }
                }
                view = current.superview
            }
            return nil
        }
    }
}
