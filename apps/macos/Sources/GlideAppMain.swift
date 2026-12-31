import Foundation
import GlideCore
import GlideSecurity
import GlideUI

#if os(macOS) && canImport(AppKit) && canImport(SwiftUI)
import AppKit
import SwiftUI

@MainActor
private final class KeyableFloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class GlideMacAppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var commandPanel: NSPanel?
    private var guidanceOverlayPanel: NSPanel?
    private var dashboardWindow: NSWindow?
    private var globalKeyMonitor: Any?
    private let viewModel = GlideAppViewModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        configureApplicationIcon()
        setupMenuBar()
        setupFloatingCommandBar()
        setupGuidanceOverlayPanel()
        setupGlobalShortcuts()
        showFloatingCommandBar()
        NSApp.activate()
    }

    private func configureApplicationIcon() {
        let candidates: [URL?] = [
            Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
            Bundle.main.url(forResource: "AppIcon-macOS", withExtension: "png"),
            Bundle.main.url(forResource: "AppIcon-UI", withExtension: "png"),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("apps/macos/Resources/AppIcon.icns")
        ]
        for case let url? in candidates {
            if let image = NSImage(contentsOf: url) {
                NSApp.applicationIconImage = image
                return
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showFloatingCommandBar()
        return true
    }

    private func setupMenuBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menuIcon = NSImage(systemSymbolName: "bird.fill", accessibilityDescription: "Glide")
            ?? NSImage(systemSymbolName: "sparkles", accessibilityDescription: "Glide")
        menuIcon?.isTemplate = true
        item.button?.image = menuIcon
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
        let panel = KeyableFloatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 112),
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
            let y = screen.visibleFrame.maxY - 140
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        }
        self.commandPanel = panel
    }

    private func setupGuidanceOverlayPanel() {
        guard let screen = NSScreen.main else { return }
        let overlay = NSPanel(
            contentRect: screen.frame,
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        overlay.isFloatingPanel = true
        overlay.level = .screenSaver
        overlay.backgroundColor = .clear
        overlay.isOpaque = false
        overlay.ignoresMouseEvents = true
        overlay.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        overlay.contentView = NSHostingView(rootView: GuidanceOverlayCanvasView(viewModel: viewModel))
        self.guidanceOverlayPanel = overlay
    }

    private func setupGlobalShortcuts() {
        // Command + Control + Option + '.' => Emergency Stop; Option + Space => Toggle Floating Command Bar
        let vm = viewModel
        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let flags = event.modifierFlags.intersection([.command, .control, .option])
            if flags == [.command, .control, .option], event.charactersIgnoringModifiers == "." {
                Task { @MainActor in
                    vm.triggerEmergencyStop()
                }
            } else if flags == [.option], event.charactersIgnoringModifiers == " " {
                Task { @MainActor in
                    self?.toggleFloatingCommandBar()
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
        NSApp.activate()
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
        NSApp.activate()
    }

    @objc private func triggerStop() {
        viewModel.triggerEmergencyStop()
    }
}

@main
@MainActor
struct GlideMacAppEntry {
    static func main() {
        let app = NSApplication.shared
        let delegate = GlideMacAppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) {
            app.run()
        }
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
