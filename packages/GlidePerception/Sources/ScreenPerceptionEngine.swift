import Foundation
import GlideCore
import GlideAccessibility
#if os(macOS)
import CoreGraphics
import ScreenCaptureKit
import Vision
#endif

/// Structured screen element matching Section 11 JSON contract.
public struct ScreenElement: Codable, Sendable, Equatable {
    public let id: String
    public let role: String
    public let label: String
    public let enabled: Bool
    public let confidence: Double
    public let bounds: AXRect?
    public let source: String // "accessibility", "ocr", "browser_dom"

    public init(id: String, role: String, label: String, enabled: Bool, confidence: Double, bounds: AXRect? = nil, source: String = "accessibility") {
        self.id = id
        self.role = role
        self.label = label
        self.enabled = enabled
        self.confidence = confidence
        self.bounds = bounds
        self.source = source
    }
}

public struct DisplayMetadata: Codable, Sendable, Equatable {
    public let displayId: Int
    public let width: Int
    public let height: Int
    public let scaleFactor: Double
    public let appearance: String // "dark" or "light"

    public init(displayId: Int = 1, width: Int = 2560, height: Int = 1664, scaleFactor: Double = 2.0, appearance: String = "dark") {
        self.displayId = displayId
        self.width = width
        self.height = height
        self.scaleFactor = scaleFactor
        self.appearance = appearance
    }
}

/// Structured multimodal representation of the authorized screen state (Section 11).
public struct ScreenState: Codable, Sendable, Equatable {
    public let application: String
    public let window: String
    public let display: DisplayMetadata
    public let elements: [ScreenElement]
    public let selectedText: String?
    public let contentTrust: ContentTrust
    public let capturedAt: String

    public init(
        application: String,
        window: String,
        display: DisplayMetadata = DisplayMetadata(),
        elements: [ScreenElement],
        selectedText: String? = nil,
        contentTrust: ContentTrust = .untrustedExternal,
        capturedAt: String = GlideClock.nowISO8601()
    ) {
        self.application = application
        self.window = window
        self.display = display
        self.elements = elements
        self.selectedText = selectedText
        self.contentTrust = contentTrust
        self.capturedAt = capturedAt
    }

    public func toJSON() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(self)
        return String(data: data, encoding: .utf8) ?? "{}"
    }
}

public struct ChangedRegion: Codable, Sendable, Equatable {
    public let x: Int
    public let y: Int
    public let width: Int
    public let height: Int
}

public struct FrameDiffResult: Codable, Sendable, Equatable {
    public let isDuplicateFrame: Bool
    public let changedRatio: Double
    public let changedRegions: [ChangedRegion]
    public let latencyMs: Double
}

/// Incremental changed-region detector & frame deduplicator (Section 8C).
/// Operates on tiled luma/grayscale buffers in <5ms so full-resolution vision models are never run continuously.
public actor IncrementalFrameDiffer {
    private var previousTileHashes: [UInt64] = []
    private var previousWidth: Int = 0
    private var previousHeight: Int = 0
    private let tileSize: Int

    public init(tileSize: Int = 64) {
        self.tileSize = max(16, tileSize)
    }

    public func analyzeLumaFrame(bytes: [UInt8], width: Int, height: Int) -> FrameDiffResult {
        let start = GlideClock.monotonicMs()
        guard width > 0, height > 0, bytes.count >= width * height else {
            return FrameDiffResult(isDuplicateFrame: true, changedRatio: 0, changedRegions: [], latencyMs: GlideClock.monotonicMs() - start)
        }

        let tilesX = (width + tileSize - 1) / tileSize
        let tilesY = (height + tileSize - 1) / tileSize
        let totalTiles = tilesX * tilesY
        var currentHashes = [UInt64](repeating: 0, count: totalTiles)
        var changed: [ChangedRegion] = []

        let sameDimensions = (width == previousWidth && height == previousHeight && previousTileHashes.count == totalTiles)

        for ty in 0..<tilesY {
            let y0 = ty * tileSize
            let y1 = min(y0 + tileSize, height)
            for tx in 0..<tilesX {
                let x0 = tx * tileSize
                let x1 = min(x0 + tileSize, width)
                var h: UInt64 = 14695981039346656037
                // Strided sampling within tile for blazing-fast change detection
                var y = y0
                while y < y1 {
                    let rowOffset = y * width
                    var x = x0
                    while x < x1 {
                        h = (h ^ UInt64(bytes[rowOffset + x])) &* 1099511628211
                        x += 4
                    }
                    y += 4
                }
                let idx = ty * tilesX + tx
                currentHashes[idx] = h
                if !sameDimensions || previousTileHashes[idx] != h {
                    changed.append(ChangedRegion(x: x0, y: y0, width: x1 - x0, height: y1 - y0))
                }
            }
        }

        previousTileHashes = currentHashes
        previousWidth = width
        previousHeight = height

        let ratio = totalTiles > 0 ? Double(changed.count) / Double(totalTiles) : 0
        return FrameDiffResult(
            isDuplicateFrame: changed.isEmpty,
            changedRatio: ratio,
            changedRegions: changed,
            latencyMs: GlideClock.monotonicMs() - start
        )
    }

    public func reset() {
        previousTileHashes.removeAll()
        previousWidth = 0
        previousHeight = 0
    }
}

/// On-screen guidance overlay instruction model (Section 11).
public enum GuidanceOverlayStyle: String, Codable, Sendable {
    case highlightBox
    case arrow
    case outlineControl
    case numberedStep
}

public struct GuidanceOverlayItem: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let stepNumber: Int?
    public let style: GuidanceOverlayStyle
    public let bounds: AXRect
    public let title: String
    public let explanation: String
    public let recommendedAction: String

    public init(
        id: String = UUID().uuidString,
        stepNumber: Int? = nil,
        style: GuidanceOverlayStyle,
        bounds: AXRect,
        title: String,
        explanation: String,
        recommendedAction: String
    ) {
        self.id = id
        self.stepNumber = stepNumber
        self.style = style
        self.bounds = bounds
        self.title = title
        self.explanation = explanation
        self.recommendedAction = recommendedAction
    }
}

/// Combines Accessibility + OCR + Browser DOM into a unified structured ScreenState,
/// while excluding Glide's own overlay windows.
public actor ScreenPerceptionEngine {
    private let accessibility: any AccessibilityProvider
    private let cache: ValidatedElementCache
    private let differ: IncrementalFrameDiffer
    private var activeOverlays: [GuidanceOverlayItem] = []

    public init(
        accessibility: any AccessibilityProvider,
        cache: ValidatedElementCache = ValidatedElementCache(),
        differ: IncrementalFrameDiffer = IncrementalFrameDiffer()
    ) {
        self.accessibility = accessibility
        self.cache = cache
        self.differ = differ
    }

    public func perceiveApplication(
        application: String,
        window: String = "",
        ocrFallbackElements: [ScreenElement] = []
    ) async throws -> ScreenState {
        let axNodes = (try? await accessibility.captureTree(application: application, maxDepth: 5)) ?? []
        if !axNodes.isEmpty {
            await cache.store(application: application, windowTitle: window, nodes: axNodes)
        }

        var elements: [ScreenElement] = []
        func collect(_ nodes: [AXElementNode]) {
            for node in nodes {
                if !node.label.isEmpty || !node.actions.isEmpty {
                    elements.append(ScreenElement(
                        id: node.id,
                        role: node.role,
                        label: node.label,
                        enabled: node.enabled,
                        confidence: node.confidence,
                        bounds: node.frame,
                        source: "accessibility"
                    ))
                }
                collect(node.children)
            }
        }
        collect(axNodes)
        elements.append(contentsOf: ocrFallbackElements)

        return ScreenState(
            application: application,
            window: window.isEmpty ? (axNodes.first?.windowTitle ?? "Main") : window,
            elements: elements,
            contentTrust: .untrustedExternal
        )
    }

    public func diffFrame(bytes: [UInt8], width: Int, height: Int) async -> FrameDiffResult {
        await differ.analyzeLumaFrame(bytes: bytes, width: width, height: height)
    }

    public func setGuidanceOverlays(_ items: [GuidanceOverlayItem]) {
        self.activeOverlays = items
    }

    public func currentGuidanceOverlays() -> [GuidanceOverlayItem] {
        activeOverlays
    }

    public func clearGuidanceOverlays() {
        activeOverlays.removeAll()
    }
}

#if os(macOS)
/// Native macOS ScreenCaptureKit + Apple Vision OCR provider, excluding Glide's own overlay windows.
public final class MacOSScreenCaptureProvider: Sendable {
    public init() {}

    public func hasScreenRecordingPermission() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    public func requestScreenRecordingPermission() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    /// Captures the primary display via ScreenCaptureKit while automatically excluding Glide's own windows/overlays.
    public func captureDisplayExcludingGlide() async throws -> CGImage {
        guard CGPreflightScreenCaptureAccess() else {
            throw GlideError.permissionDenied(
                scope: "macOS Screen Recording",
                capability: "ScreenCaptureKit",
                reason: "Grant Glide permission in System Settings > Privacy & Security > Screen & System Audio Recording."
            )
        }
        let shareable = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = shareable.displays.first else {
            throw GlideError.resourceNotFound("No active display available for ScreenCaptureKit.")
        }
        let selfPID = ProcessInfo.processInfo.processIdentifier
        let excludedApps = shareable.applications.filter { $0.processID == selfPID }
        let filter = SCContentFilter(display: display, excludingApplications: excludedApps, exceptingWindows: [])
        let config = SCStreamConfiguration()
        config.width = min(display.width, 1920)
        config.height = min(display.height, 1080)
        config.showsCursor = false
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    /// Converts a CGImage into a compact 8-bit grayscale buffer for <5ms IncrementalFrameDiffer tile analysis.
    public func extractLumaBytes(from image: CGImage, targetWidth: Int = 640, targetHeight: Int = 360) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: targetWidth * targetHeight)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        bytes.withUnsafeMutableBytes { rawPtr in
            if let ctx = CGContext(
                data: rawPtr.baseAddress,
                width: targetWidth,
                height: targetHeight,
                bitsPerComponent: 8,
                bytesPerRow: targetWidth,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) {
                ctx.interpolationQuality = .low
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
            }
        }
        return bytes
    }

    public func recognizeText(in image: CGImage) throws -> [ScreenElement] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try handler.perform([request])
        let observations = request.results ?? []
        return observations.enumerated().compactMap { idx, obs in
            guard let candidate = obs.topCandidates(1).first else { return nil }
            let box = obs.boundingBox
            return ScreenElement(
                id: "ocr_\(idx)",
                role: "text",
                label: candidate.string,
                enabled: true,
                confidence: Double(candidate.confidence),
                bounds: AXRect(x: box.origin.x, y: box.origin.y, width: box.size.width, height: box.size.height),
                source: "ocr"
            )
        }
    }
}
#endif
