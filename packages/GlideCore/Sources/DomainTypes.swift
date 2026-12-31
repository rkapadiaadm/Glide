import Foundation

/// All 8 selectable Glide operating modes (Section 20).
public enum OperatingMode: String, Codable, CaseIterable, Sendable {
    case ask = "ask"
    case guide = "guide"
    case act = "act"
    case autopilot = "autopilot"
    case teach = "teach"
    case privateSession = "private"
    case turbo = "turbo"
    case batterySaver = "battery_saver"

    public var displayName: String {
        switch self {
        case .ask: return "Ask"
        case .guide: return "Guide"
        case .act: return "Act"
        case .autopilot: return "Autopilot"
        case .teach: return "Teach"
        case .privateSession: return "Private"
        case .turbo: return "Turbo"
        case .batterySaver: return "Battery Saver"
        }
    }

    public var allowsComputerControl: Bool {
        switch self {
        case .ask, .guide: return false
        case .act, .autopilot, .teach, .privateSession, .turbo, .batterySaver: return true
        }
    }

    public var allowsPersistentMemory: Bool {
        self != .privateSession
    }

    public var allowsCloudInference: Bool {
        self != .privateSession
    }
}

/// Action risk classification (Section 18).
public enum RiskLevel: String, Codable, Comparable, Sendable {
    case low = "low"
    case medium = "medium"
    case high = "high"

    private var rank: Int {
        switch self {
        case .low: return 0
        case .medium: return 1
        case .high: return 2
        }
    }

    public static func < (lhs: RiskLevel, rhs: RiskLevel) -> Bool {
        lhs.rank < rhs.rank
    }
}

/// Provenance trust tag preventing untrusted external content from hijacking control flow.
public enum ContentTrust: String, Codable, Sendable {
    case userDirect = "user_direct"
    case systemVerified = "system_verified"
    case localDocument = "local_document"
    case untrustedExternal = "untrusted_external"
}

/// Performance-first 6-tier execution pathways (Section 6).
public enum ExecutionPathway: String, Codable, CaseIterable, Comparable, Sendable {
    case nativeAPI = "native_api"
    case deterministicLocal = "deterministic_local"
    case applicationScripting = "application_scripting"
    case semanticAccessibility = "semantic_accessibility"
    case browserDOM = "browser_dom"
    case visualControl = "visual_control"

    public var priority: Int {
        switch self {
        case .nativeAPI: return 1
        case .deterministicLocal: return 2
        case .applicationScripting: return 3
        case .semanticAccessibility: return 4
        case .browserDOM: return 5
        case .visualControl: return 6
        }
    }

    public static func < (lhs: ExecutionPathway, rhs: ExecutionPathway) -> Bool {
        lhs.priority < rhs.priority
    }
}

/// Typed, validated action request proposed by deterministic parser, planner, or workflow.
public struct GlideAction: Codable, Sendable, Equatable {
    public let id: String
    public let type: String
    public let targetApp: String?
    public let targetResource: String?
    public let parameters: [String: String]
    public let preferredPathways: [ExecutionPathway]
    public let trust: ContentTrust
    public let idempotencyKey: String
    public let isExternalSideEffect: Bool

    public init(
        id: String = UUID().uuidString,
        type: String,
        targetApp: String? = nil,
        targetResource: String? = nil,
        parameters: [String: String] = [:],
        preferredPathways: [ExecutionPathway] = [.nativeAPI, .deterministicLocal],
        trust: ContentTrust = .userDirect,
        idempotencyKey: String = UUID().uuidString,
        isExternalSideEffect: Bool = false
    ) {
        self.id = id
        self.type = type
        self.targetApp = targetApp
        self.targetResource = targetResource
        self.parameters = parameters
        self.preferredPathways = preferredPathways
        self.trust = trust
        self.idempotencyKey = idempotencyKey
        self.isExternalSideEffect = isExternalSideEffect
    }
}

/// Verified outcome returned after executing a single action.
public struct ActionResult: Codable, Sendable, Equatable {
    public let actionId: String
    public let succeeded: Bool
    public let pathwayUsed: ExecutionPathway
    public let summary: String
    public let output: [String: String]
    public let durationMs: Double
    public let verified: Bool
    public let reversible: Bool
    public let rollbackPayload: [String: String]?
    public let errorMessage: String?

    public init(
        actionId: String,
        succeeded: Bool,
        pathwayUsed: ExecutionPathway,
        summary: String,
        output: [String: String] = [:],
        durationMs: Double = 0,
        verified: Bool = true,
        reversible: Bool = false,
        rollbackPayload: [String: String]? = nil,
        errorMessage: String? = nil
    ) {
        self.actionId = actionId
        self.succeeded = succeeded
        self.pathwayUsed = pathwayUsed
        self.summary = summary
        self.output = output
        self.durationMs = durationMs
        self.verified = verified
        self.reversible = reversible
        self.rollbackPayload = rollbackPayload
        self.errorMessage = errorMessage
    }
}

/// Explicit feature verification status required by Section 3.
public enum VerificationClassification: String, Codable, Sendable {
    case implementedAndVerified = "Implemented and verified"
    case implementedAwaitingVerification = "Implemented but awaiting verification"
    case partiallyImplemented = "Partially implemented"
    case planned = "Planned"
    case blocked = "Blocked"
}

/// Structured error hierarchy across all Glide modules.
public enum GlideError: Error, LocalizedError, Sendable, Equatable {
    case emergencyStopped
    case cancelled
    case permissionDenied(scope: String, capability: String, reason: String)
    case confirmationRequired(actionType: String, risk: RiskLevel, reason: String)
    case untrustedContentBlocked(actionType: String, reason: String)
    case policyViolation(String)
    case invalidInput(String)
    case resourceNotFound(String)
    case resourceAlreadyExists(String)
    case executionFailed(pathway: ExecutionPathway, message: String)
    case verificationFailed(String)
    case timeout(operation: String, budgetMs: Int)
    case databaseError(String)
    case modelUnavailable(String)
    case localOnlyViolation(String)
    case networkUnavailable(String)
    case unsupportedOnPlatform(String)
    case cycleDetected(String)
    case pluginError(String)

    public var errorDescription: String? {
        switch self {
        case .emergencyStopped: return "Execution halted by emergency stop."
        case .cancelled: return "Operation was cancelled."
        case let .permissionDenied(scope, cap, reason):
            return "Permission denied for \(scope) [\(cap)]: \(reason)"
        case let .confirmationRequired(actionType, risk, reason):
            return "Explicit confirmation required for \(risk.rawValue)-risk action '\(actionType)': \(reason)"
        case let .untrustedContentBlocked(actionType, reason):
            return "Untrusted external content blocked from invoking '\(actionType)': \(reason)"
        case let .policyViolation(msg): return "Security policy violation: \(msg)"
        case let .invalidInput(msg): return "Invalid input: \(msg)"
        case let .resourceNotFound(msg): return "Resource not found: \(msg)"
        case let .resourceAlreadyExists(msg): return "Resource already exists: \(msg)"
        case let .executionFailed(pathway, msg):
            return "Execution failed via \(pathway.rawValue): \(msg)"
        case let .verificationFailed(msg): return "Post-action verification failed: \(msg)"
        case let .timeout(op, ms): return "Operation '\(op)' timed out after \(ms) ms."
        case let .databaseError(msg): return "Database error: \(msg)"
        case let .modelUnavailable(msg): return "AI model unavailable: \(msg)"
        case let .localOnlyViolation(msg): return "Blocked outbound cloud call in Local-Only mode: \(msg)"
        case let .networkUnavailable(msg): return "Network unavailable: \(msg)"
        case let .unsupportedOnPlatform(msg): return "Unsupported on current platform: \(msg)"
        case let .cycleDetected(msg): return "Dependency cycle detected: \(msg)"
        case let .pluginError(msg): return "Plugin error: \(msg)"
        }
    }
}

/// Thread-safe ISO-8601 timestamp helper.
public enum GlideClock {
    public static func nowISO8601() -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: Date())
    }

    public static func parseISO8601(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let parsed = formatter.date(from: value) {
            return parsed
        }
        let fallback = ISO8601DateFormatter()
        return fallback.date(from: value)
    }

    public static func monotonicMs() -> Double {
        Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000.0
    }
}
