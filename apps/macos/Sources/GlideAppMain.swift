import Foundation
import GlideCore
import GlideSecurity
import GlideUI

#if os(macOS) && canImport(AppKit) && canImport(SwiftUI)
import AppKit
import SwiftUI

@MainActor
final class GlideMacAppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var commandPanel: NSPanel?
    private var dashboardWindow: NSWindow?
    private var globalKeyMonitor: Any?
    private let viewModel = GlideAppViewModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        setupMenuBar()
        setupFloatingCommandBar()
        setupGlobalEmergencyStopMonitor()
        showFloatingCommandBar()
    }

    private func setupMenuBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "wind", accessibilityDescription: "Glide")
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Show Floating Command Bar (Opt+Space)", action: #selector(toggleFloatingCommandBar), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Open Glide Dashboard", action: #selector(openDashboard), keyEquivalent: "d"))
        menu.addItem(NSMenuItem.separator())
        let stopItem = NSMenuItem(title: "Emergency Stop (Cmd+Ctrl+Opt+.)", action: #selector(triggerStop), keyEquivalent: "")
        menu.addItem(stopItem)
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Quit Glide", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        item.menu = menu
        self.statusItem = item
    }

    private func setupFloatingCommandBar() {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 96),
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let rootView = FloatingCommandBarView(viewModel: viewModel) { [weak self] in
            self?.openDashboard()
        }
        panel.contentView = NSHostingView(rootView: rootView)
        if let screen = NSScreen.main {
            let x = screen.visibleFrame.midX - 320
            let y = screen.visibleFrame.maxY - 128
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        }
        self.commandPanel = panel
    }

    private func setupGlobalEmergencyStopMonitor() {
        // Command + Control + Option + '.' emergency stop monitor (avoids macOS Force Quit Cmd+Opt+Esc)
        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let flags = event.modifierFlags.intersection([.command, .control, .option])
            if flags == [.command, .control, .option], event.charactersIgnoringModifiers == "." {
                Task { @MainActor in
                    self?.viewModel.triggerEmergencyStop()
                }
            }
        }
    }

    @objc private func toggleFloatingCommandBar() {
        guard let panel = commandPanel else { return }
        if panel.isVisible {
            panel.orderOut(nil)
        } else {
            showFloatingCommandBar()
        }
    }

    private func showFloatingCommandBar() {
        commandPanel?.makeKeyAndOrderFront(nil)
    }

    @objc private func openDashboard() {
        if dashboardWindow == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1020, height: 680),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            window.title = "Glide — Think it. Say it. Done."
            window.center()
            window.contentView = NSHostingView(rootView: GlideMainDashboardView(viewModel: viewModel))
            self.dashboardWindow = window
        }
        dashboardWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func triggerStop() {
        viewModel.triggerEmergencyStop()
    }
}

@main
struct GlideMacAppEntry {
    static func main() {
        let app = NSApplication.shared
        let delegate = GlideMacAppDelegate()
        app.delegate = delegate
        app.run()
    }
}
#else
@main
struct GlideMacAppNonMacStub {
    static func main() {
        print("GlideApp is the native macOS SwiftUI/AppKit desktop application.")
        print("On Linux, use the `glide` CLI executable (`swift run glide --help`) to run commands, diagnostics, and benchmarks.")
    }
}
#endif
