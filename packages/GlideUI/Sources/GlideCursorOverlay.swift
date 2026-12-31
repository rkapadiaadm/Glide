#if os(macOS) && canImport(SwiftUI)
import AppKit
import ApplicationServices
import Combine
import Foundation
import GlideCore
import GlideExecutor
import SwiftUI

/// Observable state backing the click-through Glide Cursor overlay (uses ObservableObject for macOS 27 CLT compatibility).
@MainActor
public final class GlideCursorOverlayState: ObservableObject {
    @Published public var label: String = ""
    @Published public var isError: Bool = false
    @Published public var rippleScale: CGFloat = 0.2
    @Published public var rippleOpacity: Double = 0.0
    @Published public var overlayOpacity: Double = 0.0

    public init() {}
}

/// Iridescent autonomous pointer shape with crisp white outline and soft aurora glow.
private struct GlidePointerShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        // Sharp modern arrow tip at (0, 0)
        p.move(to: CGPoint(x: rect.minX + 1, y: rect.minY + 1))
        p.addLine(to: CGPoint(x: rect.minX + 1, y: rect.minY + 23))
        p.addLine(to: CGPoint(x: rect.minX + 6.8, y: rect.minY + 17.6))
        p.addLine(to: CGPoint(x: rect.minX + 11.4, y: rect.minY + 26.2))
        p.addLine(to: CGPoint(x: rect.minX + 14.8, y: rect.minY + 24.4))
        p.addLine(to: CGPoint(x: rect.minX + 10.2, y: rect.minY + 15.8))
        p.addLine(to: CGPoint(x: rect.minX + 18.2, y: rect.minY + 15.8))
        p.closeSubpath()
        return p
    }
}

/// SwiftUI view rendered inside the transparent, click-through Glide Cursor NSPanel.
private struct GlideCursorOverlayView: View {
    @ObservedObject var state: GlideCursorOverlayState

    var body: some View {
        ZStack(alignment: .topLeading) {
            // Expanding click ripple centered at the cursor tip (16, 16)
            Circle()
                .stroke(
                    LinearGradient(
                        colors: state.isError
                            ? [Color(red: 1.0, green: 0.36, blue: 0.40), Color(red: 1.0, green: 0.62, blue: 0.35)]
                            : [Color(red: 0.16, green: 0.85, blue: 0.98), Color(red: 0.56, green: 0.38, blue: 1.0)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 2.5
                )
                .frame(width: 30, height: 30)
                .scaleEffect(state.rippleScale)
                .opacity(state.rippleOpacity)
                .offset(x: 1, y: 1)

            // Iridescent Glide cursor arrow
            GlidePointerShape()
                .fill(
                    LinearGradient(
                        colors: state.isError
                            ? [Color(red: 1.0, green: 0.36, blue: 0.40), Color(red: 0.95, green: 0.24, blue: 0.45)]
                            : [
                                Color(red: 0.16, green: 0.86, blue: 0.98),
                                Color(red: 0.24, green: 0.52, blue: 1.0),
                                Color(red: 0.62, green: 0.34, blue: 1.0),
                                Color(red: 1.0, green: 0.42, blue: 0.56),
                            ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    GlidePointerShape()
                        .stroke(Color.white.opacity(0.95), lineWidth: 1.5)
                )
                .shadow(
                    color: (state.isError ? Color.red : Color(red: 0.32, green: 0.68, blue: 1.0)).opacity(0.65),
                    radius: 8,
                    x: 0,
                    y: 2
                )
                .frame(width: 24, height: 30)
                .offset(x: 15, y: 15)

            // Floating status badge beside the cursor
            if !state.label.isEmpty {
                HStack(spacing: 6) {
                    Circle()
                        .fill(state.isError ? Color(red: 1.0, green: 0.38, blue: 0.42) : Color(red: 0.20, green: 0.88, blue: 0.96))
                        .frame(width: 6, height: 6)
                    Text(state.label)
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                        .foregroundColor(.white)
                        .lineLimit(1)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(Color(red: 0.08, green: 0.10, blue: 0.16).opacity(0.88))
                        .overlay(
                            Capsule()
                                .stroke(
                                    LinearGradient(
                                        colors: state.isError
                                            ? [Color.red.opacity(0.75), Color.orange.opacity(0.55)]
                                            : [Color(red: 0.22, green: 0.85, blue: 0.98).opacity(0.75), Color(red: 0.62, green: 0.38, blue: 1.0).opacity(0.7)],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    ),
                                    lineWidth: 1
                                )
                        )
                )
                .shadow(color: Color.black.opacity(0.35), radius: 8, x: 0, y: 3)
                .offset(x: 34, y: 24)
            }
        }
        .frame(width: 280, height: 84, alignment: .topLeading)
        .opacity(state.overlayOpacity)
    }
}

/// Manages a click-through, floating autonomous Glide Cursor overlay that visually glides
/// toward Dock icons, target application windows, and coordinates as Glide executes actions.
@MainActor
public final class GlideCursorController {
    public static let shared = GlideCursorController()

    private let panelWidth: CGFloat = 280
    private let panelHeight: CGFloat = 84
    /// Tip of the pointer arrow in panel-local top-left coordinates.
    private let tipOffsetX: CGFloat = 16
    private let tipOffsetYFromTop: CGFloat = 16

    private var panel: NSPanel?
    private let state = GlideCursorOverlayState()
    private var currentTipLocation: CGPoint?
    private var animationTask: Task<Void, Never>?
    private var fadeTask: Task<Void, Never>?

    private init() {}

    /// Handles an ExecutionEngine lifecycle event by animating the Glide Cursor toward the action's target.
    public func handleActionEvent(action: GlideAction, phase: ActionLifecyclePhase, result: ActionResult?) {
        let targetApp = resolveDisplayAppName(for: action)
        switch phase {
        case .starting:
            let label = startingLabel(for: action, appName: targetApp)
            let dest = resolveStartingTargetPoint(for: action, appName: targetApp)
            flyTo(dest, label: label, isError: false, pulseAtEnd: true, autoHideAfter: nil)

        case .succeeded:
            let doneLabel = result?.summary ?? "Done"
            let appForWindow = targetApp
            animationTask?.cancel()
            fadeTask?.cancel()
            animationTask = Task { @MainActor [weak self] in
                guard let self else { return }
                var destination: CGPoint? = self.resolveCoordinateParameters(action)
                if destination == nil, let appForWindow {
                    // Poll briefly for the newly launched/activated app window to appear on screen
                    for _ in 0..<10 {
                        if Task.isCancelled { return }
                        if let winPt = self.findAppWindowTitleBarPoint(appName: appForWindow) {
                            destination = winPt
                            break
                        }
                        try? await Task.sleep(nanoseconds: 180_000_000)
                    }
                }
                if Task.isCancelled { return }
                if let dest = destination {
                    await self.animateBezierGlide(to: dest, durationSeconds: 0.48, label: doneLabel, isError: false, pulseAtEnd: true)
                } else {
                    self.state.label = doneLabel
                    self.state.isError = false
                    self.triggerRipple()
                }
                self.scheduleFadeOut(afterSeconds: 1.4)
            }

        case .failed:
            let errLabel = result?.errorMessage ?? "Couldn't complete \(action.type)"
            state.label = errLabel
            state.isError = true
            ensurePanelVisible()
            triggerRipple()
            scheduleFadeOut(afterSeconds: 2.0)
        }
    }

    /// Immediately hides the Glide Cursor (e.g. when toggled off in Settings or on Emergency Stop).
    public func hideImmediately() {
        animationTask?.cancel()
        fadeTask?.cancel()
        state.overlayOpacity = 0.0
        panel?.orderOut(nil)
    }

    // MARK: - Animation

    private func flyTo(_ destination: CGPoint, label: String, isError: Bool, pulseAtEnd: Bool, autoHideAfter: Double?) {
        animationTask?.cancel()
        fadeTask?.cancel()
        animationTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.animateBezierGlide(to: destination, durationSeconds: 0.55, label: label, isError: isError, pulseAtEnd: pulseAtEnd)
            if let delay = autoHideAfter {
                self.scheduleFadeOut(afterSeconds: delay)
            }
        }
    }

    private func animateBezierGlide(
        to destination: CGPoint,
        durationSeconds: Double,
        label: String,
        isError: Bool,
        pulseAtEnd: Bool
    ) async {
        ensurePanelVisible()
        state.label = label
        state.isError = isError
        withAnimation(.easeOut(duration: 0.16)) {
            state.overlayOpacity = 1.0
        }

        let start = currentTipLocation ?? defaultStartPoint()
        currentTipLocation = start
        movePanelTip(to: start)

        // Quadratic Bezier control point slightly offset perpendicular to the flight vector
        let dx = destination.x - start.x
        let dy = destination.y - start.y
        let dist = hypot(dx, dy)
        let arcOffset = min(90.0, max(24.0, dist * 0.18))
        let midX = (start.x + destination.x) * 0.5
        let midY = (start.y + destination.y) * 0.5
        let perpX = dist > 1 ? (-dy / dist) * arcOffset : 0
        let perpY = dist > 1 ? (dx / dist) * arcOffset : arcOffset
        let control = CGPoint(x: midX + perpX, y: midY + perpY)

        let steps = max(12, Int(durationSeconds / 0.016))
        let stepNs = UInt64((durationSeconds / Double(steps)) * 1_000_000_000)

        for i in 1...steps {
            if Task.isCancelled { return }
            let rawT = Double(i) / Double(steps)
            // Smooth cubic ease-in-out
            let t: CGFloat = rawT < 0.5
                ? CGFloat(4.0 * rawT * rawT * rawT)
                : CGFloat(1.0 - pow(-2.0 * rawT + 2.0, 3.0) / 2.0)
            let inv = 1.0 - t
            let x = inv * inv * start.x + 2.0 * inv * t * control.x + t * t * destination.x
            let y = inv * inv * start.y + 2.0 * inv * t * control.y + t * t * destination.y
            let pt = CGPoint(x: x, y: y)
            currentTipLocation = pt
            movePanelTip(to: pt)
            try? await Task.sleep(nanoseconds: stepNs)
        }

        currentTipLocation = destination
        movePanelTip(to: destination)
        if pulseAtEnd {
            triggerRipple()
        }
    }

    private func triggerRipple() {
        state.rippleScale = 0.25
        state.rippleOpacity = 0.95
        withAnimation(.easeOut(duration: 0.45)) {
            state.rippleScale = 2.0
            state.rippleOpacity = 0.0
        }
    }

    private func scheduleFadeOut(afterSeconds: Double) {
        fadeTask?.cancel()
        fadeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(afterSeconds * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.3)) {
                self.state.overlayOpacity = 0.0
            }
            try? await Task.sleep(nanoseconds: 320_000_000)
            guard !Task.isCancelled else { return }
            self.panel?.orderOut(nil)
            self.currentTipLocation = nil
        }
    }

    // MARK: - Panel management

    private func ensurePanelVisible() {
        if panel == nil {
            let p = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: panelWidth, height: panelHeight),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.level = .screenSaver
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = false
            p.ignoresMouseEvents = true
            let hosting = NSHostingView(rootView: GlideCursorOverlayView(state: state))
            hosting.frame = NSRect(x: 0, y: 0, width: panelWidth, height: panelHeight)
            p.contentView = hosting
            panel = p
        }
        panel?.orderFrontRegardless()
    }

    private func movePanelTip(to screenPoint: CGPoint) {
        guard let panel else { return }
        let originX = screenPoint.x - tipOffsetX
        let originY = screenPoint.y - (panelHeight - tipOffsetYFromTop)
        panel.setFrameOrigin(NSPoint(x: originX, y: originY))
    }

    private func defaultStartPoint() -> CGPoint {
        let mouse = NSEvent.mouseLocation
        if mouse != .zero {
            return mouse
        }
        let frame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return CGPoint(x: frame.midX, y: frame.maxY - 90)
    }

    // MARK: - Target Resolution

    private func startingLabel(for action: GlideAction, appName: String?) -> String {
        switch action.type {
        case "app.open":
            return "Opening \(appName ?? "app")…"
        case "app.switch":
            return "Switching to \(appName ?? "app")…"
        case "app.quit":
            return "Quitting \(appName ?? "app")…"
        case "app.open_url":
            if let raw = action.parameters["url"] ?? action.targetResource, let url = URL(string: raw) {
                if url.scheme == "file" {
                    return "Opening \(url.lastPathComponent)…"
                }
                return "Opening \(url.host ?? raw)…"
            }
            return "Opening link…"
        case "local.calculate":
            return "Calculating…"
        default:
            if let appName {
                return "Working in \(appName)…"
            }
            return "Running \(action.type)…"
        }
    }

    private func resolveDisplayAppName(for action: GlideAction) -> String? {
        if let explicit = action.parameters["app_name"], !explicit.isEmpty {
            return explicit
        }
        if action.type == "app.open_url" {
            if let raw = action.parameters["url"] ?? action.targetResource, let url = URL(string: raw) {
                if url.scheme == "file" {
                    return "Finder"
                }
                if let appURL = NSWorkspace.shared.urlForApplication(toOpen: url) {
                    return appURL.deletingPathExtension().lastPathComponent
                }
            }
            return "Safari"
        }
        if let targetApp = action.targetApp, !targetApp.isEmpty {
            return targetApp
        }
        if action.type.hasPrefix("file.") { return "Finder" }
        if action.type.hasPrefix("document.") { return "TextEdit" }
        if action.type.hasPrefix("reminders.") { return "Reminders" }
        if action.type.hasPrefix("calendar.") { return "Calendar" }
        return nil
    }

    private func resolveCoordinateParameters(_ action: GlideAction) -> CGPoint? {
        guard let xStr = action.parameters["x"], let yStr = action.parameters["y"],
              let x = Double(xStr), let y = Double(yStr) else {
            return nil
        }
        return cgPointToAppKit(CGPoint(x: x, y: y))
    }

    private func resolveStartingTargetPoint(for action: GlideAction, appName: String?) -> CGPoint {
        if let coord = resolveCoordinateParameters(action) {
            return coord
        }
        if let appName {
            if let dockPt = findDockIconCenter(appName: appName) {
                return dockPt
            }
            if let winPt = findAppWindowTitleBarPoint(appName: appName) {
                return winPt
            }
        }
        // Fallback: bottom-center of main screen (above Dock area)
        let frame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return CGPoint(x: frame.midX, y: frame.minY + 48)
    }

    /// Converts a CoreGraphics / Accessibility top-left screen point to AppKit bottom-left coordinates.
    private func cgPointToAppKit(_ cgPoint: CGPoint) -> CGPoint {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? NSScreen.main?.frame.height ?? 900
        return CGPoint(x: cgPoint.x, y: primaryHeight - cgPoint.y)
    }

    /// Locates an app's icon center in the macOS Dock using Accessibility when permission is granted.
    private func findDockIconCenter(appName: String) -> CGPoint? {
        guard AXIsProcessTrusted() else { return nil }
        guard let dockApp = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else {
            return nil
        }
        let dockElement = AXUIElementCreateApplication(dockApp.processIdentifier)
        var childrenRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(dockElement, kAXChildrenAttribute as CFString, &childrenRef) == .success,
              let children = childrenRef as? [AXUIElement] else {
            return nil
        }

        let needle = appName.lowercased()
        for child in children {
            var listChildrenRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(child, kAXChildrenAttribute as CFString, &listChildrenRef) == .success,
                  let items = listChildrenRef as? [AXUIElement] else {
                continue
            }
            for item in items {
                var titleRef: CFTypeRef?
                guard AXUIElementCopyAttributeValue(item, kAXTitleAttribute as CFString, &titleRef) == .success,
                      let title = titleRef as? String else {
                    continue
                }
                let titleLower = title.lowercased()
                if titleLower == needle || titleLower.contains(needle) || needle.contains(titleLower) {
                    var posRef: CFTypeRef?
                    var sizeRef: CFTypeRef?
                    if AXUIElementCopyAttributeValue(item, kAXPositionAttribute as CFString, &posRef) == .success,
                       AXUIElementCopyAttributeValue(item, kAXSizeAttribute as CFString, &sizeRef) == .success,
                       let posVal = posRef, CFGetTypeID(posVal) == AXValueGetTypeID(),
                       let sizeVal = sizeRef, CFGetTypeID(sizeVal) == AXValueGetTypeID() {
                        var cgPos = CGPoint.zero
                        var cgSize = CGSize.zero
                        AXValueGetValue(posVal as! AXValue, .cgPoint, &cgPos)
                        AXValueGetValue(sizeVal as! AXValue, .cgSize, &cgSize)
                        let centerCG = CGPoint(x: cgPos.x + cgSize.width * 0.5, y: cgPos.y + cgSize.height * 0.5)
                        return cgPointToAppKit(centerCG)
                    }
                }
            }
        }
        return nil
    }

    /// Locates the title-bar center of the frontmost on-screen window belonging to `appName`.
    private func findAppWindowTitleBarPoint(appName: String) -> CGPoint? {
        let needle = appName.lowercased()
        guard let targetApp = NSWorkspace.shared.runningApplications.first(where: {
            let name = $0.localizedName?.lowercased() ?? ""
            return name == needle || name.contains(needle) || needle.contains(name)
        }) else {
            return nil
        }
        let pid = targetApp.processIdentifier
        guard let infoList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        for info in infoList {
            guard let ownerPID = info[kCGWindowOwnerPID as String] as? pid_t, ownerPID == pid else { continue }
            let layer = info[kCGWindowLayer as String] as? Int ?? 0
            guard layer == 0 else { continue }
            guard let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: boundsDict),
                  rect.width >= 120, rect.height >= 80 else {
                continue
            }
            let titleBarCG = CGPoint(x: rect.midX, y: rect.minY + 24)
            return cgPointToAppKit(titleBarCG)
        }
        return nil
    }
}
#endif
