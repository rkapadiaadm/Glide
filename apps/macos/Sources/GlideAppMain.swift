import Foundation
import GlideCore
import GlideSecurity
import GlideUI

#if os(macOS) && canImport(AppKit) && canImport(SwiftUI)
import AppKit
import Combine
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
    private var commandHostingView: NSHostingView<FloatingCommandBarView>?
    private var panelResizeCancellable: AnyCancellable?
    private let panelAutosaveName = "GlideFloatingCommandBar"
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
        menu.addItem(NSMenuItem(title: "Reset Command Bar Position", action: #selector(resetCommandBarPosition), keyEquivalent: ""))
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
        let hosting = NSHostingView(rootView: rootView)
        hosting.sizingOptions = []
        panel.contentView = hosting
        self.commandHostingView = hosting
        self.commandPanel = panel

        if !panel.setFrameUsingName(panelAutosaveName) {
            positionPanelDefaultTopCenter(panel)
        }
        panel.setFrameAutosaveName(panelAutosaveName)
        resizeCommandPanelToFit()

        panelResizeCancellable = viewModel.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    self?.resizeCommandPanelToFit()
                }
            }
    }

    private func positionPanelDefaultTopCenter(_ panel: NSPanel) {
        if let screen = NSScreen.main {
            let width = panel.frame.width > 0 ? panel.frame.width : 640
            let height = panel.frame.height > 0 ? panel.frame.height : 112
            let x = screen.visibleFrame.midX - (width / 2.0)
            let y = screen.visibleFrame.maxY - height - 28
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        }
    }

    private func resizeCommandPanelToFit() {
        guard let panel = commandPanel, let hosting = commandHostingView else { return }
        let fitting = hosting.fittingSize
        let targetWidth: CGFloat = 640
        let targetHeight = max(104, min(420, ceil(fitting.height)))
        var frame = panel.frame
        guard abs(frame.height - targetHeight) > 1.0 || abs(frame.width - targetWidth) > 1.0 else { return }
        let topY = frame.maxY
        frame.size.width = targetWidth
        frame.size.height = targetHeight
        frame.origin.y = topY - targetHeight
        panel.setFrame(frame, display: true, animate: false)
    }

    @objc private func resetCommandBarPosition() {
        guard let panel = commandPanel else { return }
        NSWindow.removeFrame(usingName: panelAutosaveName)
        resizeCommandPanelToFit()
        positionPanelDefaultTopCenter(panel)
        panel.saveFrame(usingName: panelAutosaveName)
        showFloatingCommandBar()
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
        resizeCommandPanelToFit()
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
