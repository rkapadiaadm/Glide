import Foundation
import GlideCore
#if os(macOS)
import AppKit
import ApplicationServices
#endif

public struct AXRect: Codable, Sendable, Equatable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public struct AXElementNode: Codable, Sendable, Equatable {
    public let id: String
    public let application: String
    public let windowTitle: String
    public let role: String
    public let label: String
    public let value: String?
    public let enabled: Bool
    public let focused: Bool
    public let frame: AXRect
    public let actions: [String]
    public let confidence: Double
    public let children: [AXElementNode]

    public init(
        id: String,
        application: String,
        windowTitle: String,
        role: String,
        label: String,
        value: String? = nil,
        enabled: Bool = true,
        focused: Bool = false,
        frame: AXRect = AXRect(x: 0, y: 0, width: 0, height: 0),
        actions: [String] = [],
        confidence: Double = 0.99,
        children: [AXElementNode] = []
    ) {
        self.id = id
        self.application = application
        self.windowTitle = windowTitle
        self.role = role
        self.label = label
        self.value = value
        self.enabled = enabled
        self.focused = focused
        self.frame = frame
        self.actions = actions
        self.confidence = confidence
        self.children = children
    }
}

public protocol AccessibilityProvider: Sendable {
    func isAccessibilityTrusted() async -> Bool
    func captureTree(application: String, maxDepth: Int) async throws -> [AXElementNode]
    func performAction(elementId: String, actionName: String, value: String?) async throws -> Bool
}

/// High-speed validated accessibility element cache targeting <30ms (sub-millisecond) lookup
/// with strict window/app invalidation and pre-interaction state verification (Section 6, 7, 8D).
public actor ValidatedElementCache {
    private struct CacheBucket {
        let application: String
        let windowTitle: String
        let elementsById: [String: AXElementNode]
        let elementsByRoleAndLabel: [String: AXElementNode]
        let capturedAtMs: Double
    }

    private var buckets: [String: CacheBucket] = [:]
    private let ttlMs: Double

    public init(ttlMs: Double = 5000.0) {
        self.ttlMs = ttlMs
    }

    public func store(application: String, windowTitle: String, nodes: [AXElementNode]) {
        var flat: [AXElementNode] = []
        func flatten(_ list: [AXElementNode]) {
            for n in list {
                flat.append(n)
                flatten(n.children)
            }
        }
        flatten(nodes)

        var byId: [String: AXElementNode] = [:]
        var byKey: [String: AXElementNode] = [:]
        for node in flat {
            byId[node.id] = node
            let key = "\(node.role.lowercased())::\(node.label.lowercased())"
            byKey[key] = node
        }
        buckets[application.lowercased()] = CacheBucket(
            application: application,
            windowTitle: windowTitle,
            elementsById: byId,
            elementsByRoleAndLabel: byKey,
            capturedAtMs: GlideClock.monotonicMs()
        )
    }

    public func lookup(application: String, expectedWindow: String? = nil, role: String, label: String) -> AXElementNode? {
        guard let bucket = buckets[application.lowercased()] else { return nil }
        if (GlideClock.monotonicMs() - bucket.capturedAtMs) > ttlMs {
            buckets.removeValue(forKey: application.lowercased())
            return nil
        }
        if let expectedWindow, !expectedWindow.isEmpty, bucket.windowTitle.lowercased() != expectedWindow.lowercased() {
            return nil
        }
        let exactKey = "\(role.lowercased())::\(label.lowercased())"
        if let exact = bucket.elementsByRoleAndLabel[exactKey], exact.enabled {
            return exact
        }
        // Fuzzy contains fallback within cached tree
        let lowerLabel = label.lowercased()
        let lowerRole = role.lowercased()
        return bucket.elementsById.values.first {
            $0.enabled && ($0.role.lowercased() == lowerRole || lowerRole.isEmpty) && $0.label.lowercased().contains(lowerLabel)
        }
    }

    public func invalidate(application: String) {
        buckets.removeValue(forKey: application.lowercased())
    }

    public func invalidateAll() {
        buckets.removeAll()
    }
}

/// Cross-platform / in-memory semantic accessibility provider for Linux CI and automated tests.
public actor InMemoryAccessibilityProvider: AccessibilityProvider {
    private var trees: [String: [AXElementNode]] = [:]
    private var trusted: Bool = true
    public private(set) var performedActions: [(elementId: String, actionName: String, value: String?)] = []

    public init() {}

    public func setTrusted(_ value: Bool) { trusted = value }

    public func registerTree(application: String, nodes: [AXElementNode]) {
        trees[application.lowercased()] = nodes
    }

    public func isAccessibilityTrusted() async -> Bool { trusted }

    public func captureTree(application: String, maxDepth: Int = 6) async throws -> [AXElementNode] {
        guard trusted else {
            throw GlideError.permissionDenied(scope: "accessibility", capability: "ax.read", reason: "Accessibility permission denied.")
        }
        return trees[application.lowercased()] ?? []
    }

    public func performAction(elementId: String, actionName: String, value: String?) async throws -> Bool {
        guard trusted else {
            throw GlideError.permissionDenied(scope: "accessibility", capability: "ax.act", reason: "Accessibility permission denied.")
        }
        performedActions.append((elementId, actionName, value))
        return true
    }
}

#if os(macOS)
/// Native macOS Accessibility provider wrapping live AXUIElement handles for real semantic action dispatch.
public final class MacOSAccessibilityProvider: AccessibilityProvider, @unchecked Sendable {
    private let lock = NSLock()
    private var liveElements: [String: AXUIElement] = [:]

    public init() {}

    public func isAccessibilityTrusted() async -> Bool {
        AXIsProcessTrusted()
    }

    public func captureTree(application: String, maxDepth: Int = 5) async throws -> [AXElementNode] {
        guard AXIsProcessTrusted() else {
            throw GlideError.permissionDenied(
                scope: "macOS Accessibility",
                capability: "AXIsProcessTrusted",
                reason: "Grant Glide permission in System Settings > Privacy & Security > Accessibility."
            )
        }
        guard let running = NSWorkspace.shared.runningApplications.first(where: {
            ($0.localizedName?.lowercased() == application.lowercased()) ||
            ($0.bundleIdentifier?.lowercased() == application.lowercased())
        }) else {
            throw GlideError.resourceNotFound("Running application '\(application)' not found.")
        }

        let appElement = AXUIElementCreateApplication(running.processIdentifier)
        var counter = 0
        var capturedHandles: [String: AXUIElement] = [:]
        let nodes = inspectElement(
            appElement,
            appName: application,
            windowTitle: "",
            depth: 0,
            maxDepth: maxDepth,
            counter: &counter,
            handles: &capturedHandles
        )

        lock.lock()
        for (k, v) in capturedHandles {
            liveElements[k] = v
        }
        lock.unlock()
        return nodes
    }

    public func performAction(elementId: String, actionName: String, value: String?) async throws -> Bool {
        guard AXIsProcessTrusted() else {
            throw GlideError.permissionDenied(
                scope: "macOS Accessibility",
                capability: "AXUIElementPerformAction",
                reason: "Accessibility permission denied."
            )
        }
        lock.lock()
        let handle = liveElements[elementId]
        lock.unlock()

        guard let element = handle else {
            throw GlideError.resourceNotFound("Cached AXUIElement handle '\(elementId)' expired or not found; re-capture accessibility tree.")
        }

        // Validate element is still enabled before interacting
        var enabledRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXEnabledAttribute as CFString, &enabledRef) == .success,
           let enabled = enabledRef as? Bool, !enabled {
            throw GlideError.executionFailed(pathway: .semanticAccessibility, message: "Target UI element '\(elementId)' is disabled.")
        }

        if let value, actionName == "AXSetValue" || actionName == "type" {
            let err = AXUIElementSetAttributeValue(element, kAXValueAttribute as CFString, value as CFTypeRef)
            guard err == .success else {
                throw GlideError.executionFailed(pathway: .semanticAccessibility, message: "AXUIElementSetAttributeValue failed with AXError \(err.rawValue).")
            }
            return true
        }

        let err = AXUIElementPerformAction(element, actionName as CFString)
        guard err == .success else {
            throw GlideError.executionFailed(pathway: .semanticAccessibility, message: "AXUIElementPerformAction(\(actionName)) failed with AXError \(err.rawValue).")
        }
        return true
    }

    private func inspectElement(
        _ element: AXUIElement,
        appName: String,
        windowTitle: String,
        depth: Int,
        maxDepth: Int,
        counter: inout Int,
        handles: inout [String: AXUIElement]
    ) -> [AXElementNode] {
        guard depth <= maxDepth, counter < 400 else { return [] }
        var roleRef: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleRef)
        let role = (roleRef as? String) ?? "AXUnknown"

        var titleRef: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &titleRef)
        var descRef: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXDescriptionAttribute as CFString, &descRef)
        let label = (titleRef as? String) ?? (descRef as? String) ?? ""

        let currentWindow = (role == "AXWindow" && !label.isEmpty) ? label : windowTitle

        var enabledRef: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXEnabledAttribute as CFString, &enabledRef)
        let enabled = (enabledRef as? Bool) ?? true

        var actionsRef: CFArray?
        AXUIElementCopyActionNames(element, &actionsRef)
        let actions = (actionsRef as? [String]) ?? []

        // Extract screen bounds via AXPosition + AXSize for guidance overlays
        var rect = AXRect(x: 0, y: 0, width: 0, height: 0)
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRef) == .success,
           AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
           let posVal = posRef, CFGetTypeID(posVal) == AXValueGetTypeID(),
           let sizeVal = sizeRef, CFGetTypeID(sizeVal) == AXValueGetTypeID() {
            var pt = CGPoint.zero
            var sz = CGSize.zero
            AXValueGetValue(posVal as! AXValue, .cgPoint, &pt)
            AXValueGetValue(sizeVal as! AXValue, .cgSize, &sz)
            rect = AXRect(x: Double(pt.x), y: Double(pt.y), width: Double(sz.width), height: Double(sz.height))
        }

        var childrenRef: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenRef)
        let axChildren = (childrenRef as? [AXUIElement]) ?? []

        counter += 1
        let nodeId = "\(appName.lowercased())_\(role.lowercased())_\(counter)"
        handles[nodeId] = element

        var childNodes: [AXElementNode] = []
        if depth < maxDepth {
            for child in axChildren.prefix(40) {
                childNodes.append(contentsOf: inspectElement(
                    child,
                    appName: appName,
                    windowTitle: currentWindow,
                    depth: depth + 1,
                    maxDepth: maxDepth,
                    counter: &counter,
                    handles: &handles
                ))
            }
        }

        return [AXElementNode(
            id: nodeId,
            application: appName,
            windowTitle: currentWindow,
            role: role,
            label: label,
            enabled: enabled,
            frame: rect,
            actions: actions,
            confidence: 0.99,
            children: childNodes
        )]
    }
}
#endif
