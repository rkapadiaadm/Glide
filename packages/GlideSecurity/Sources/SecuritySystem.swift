import Foundation
import GlideCore
#if os(macOS)
import Security
#endif

/// Independent, lock-protected emergency stop controller that bypasses the AI model entirely.
/// Default macOS shortcut: Command + Control + Option + . (configurable, avoids macOS Force Quit Cmd+Opt+Esc).
public final class EmergencyStopController: @unchecked Sendable {
    private let lock = NSLock()
    private var _isStopped: Bool = false
    private var _generation: UInt64 = 0
    private var _lastTriggerTimestampMs: Double?
    private var _handlers: [UUID: @Sendable () -> Void] = [:]

    public static let defaultShortcutDescription = "Command+Control+Option+."

    public init() {}

    public var isStopped: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isStopped
    }

    public var generation: UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return _generation
    }

    @discardableResult
    public func registerHandler(_ handler: @escaping @Sendable () -> Void) -> UUID {
        let id = UUID()
        lock.lock()
        _handlers[id] = handler
        lock.unlock()
        return id
    }

    public func unregisterHandler(_ id: UUID) {
        lock.lock()
        _handlers.removeValue(forKey: id)
        lock.unlock()
    }

    /// Triggers emergency stop synchronously across all active handlers and returns elapsed ms.
    @discardableResult
    public func trigger(reason: String = "User emergency stop") -> Double {
        let start = GlideClock.monotonicMs()
        lock.lock()
        _isStopped = true
        _generation &+= 1
        _lastTriggerTimestampMs = start
        let callbacks = Array(_handlers.values)
        lock.unlock()

        for callback in callbacks {
            callback()
        }
        return GlideClock.monotonicMs() - start
    }

    public func reset() {
        lock.lock()
        _isStopped = false
        lock.unlock()
    }

    public func ensureNotStopped() throws {
        if isStopped {
            throw GlideError.emergencyStopped
        }
    }
}

/// Deterministic action risk classifier implementing Section 18.
public struct ActionRiskClassifier: Sendable {
    public init() {}

    public func classify(_ action: GlideAction) -> RiskLevel {
        let t = action.type.lowercased()

        // High risk: destructive, external comms, submissions, purchases, permissions, installs
        let highRiskPrefixes = [
            "file.delete", "file.remove", "file.overwrite",
            "mail.send", "message.send", "slack.send", "social.publish",
            "browser.submit", "form.submit", "payment.", "purchase.",
            "system.install", "security.change_permission", "share.external",
            "shell.", "exec.", "process.spawn_arbitrary"
        ]
        if highRiskPrefixes.contains(where: { t.hasPrefix($0) || t == $0 }) || action.isExternalSideEffect {
            return .high
        }

        // Medium risk: mutating local files, documents, preferences, calendar/reminders writes
        let mediumRiskPrefixes = [
            "file.rename", "file.move", "file.organize", "file.create_folder",
            "document.write", "document.edit", "spreadsheet.write", "spreadsheet.format",
            "calendar.create", "reminders.create", "preferences.set", "fusion.modify",
            "browser.fill", "browser.click", "ui.type", "ui.click", "app.quit"
        ]
        if mediumRiskPrefixes.contains(where: { t.hasPrefix($0) || t == $0 }) {
            return .medium
        }

        // Low risk: read-only, calculations, drafts, opening/switching permitted apps
        return .low
    }
}

public enum PermissionScopeType: String, Codable, Sendable {
    case system
    case application
    case folder
    case connector
    case plugin
    case cloud
}

public enum PermissionDecision: String, Codable, Sendable {
    case allow
    case ask
    case deny
}

public struct PermissionGrant: Codable, Sendable, Equatable {
    public let id: String
    public let scopeType: PermissionScopeType
    public let scopeIdentifier: String
    public let capability: String
    public let decision: PermissionDecision
    public let expiresAt: String?
    public let revokedAt: String?

    public init(
        id: String = UUID().uuidString,
        scopeType: PermissionScopeType,
        scopeIdentifier: String,
        capability: String,
        decision: PermissionDecision,
        expiresAt: String? = nil,
        revokedAt: String? = nil
    ) {
        self.id = id
        self.scopeType = scopeType
        self.scopeIdentifier = scopeIdentifier
        self.capability = capability
        self.decision = decision
        self.expiresAt = expiresAt
        self.revokedAt = revokedAt
    }

    public var isActive: Bool {
        if revokedAt != nil { return false }
        if let exp = expiresAt, let expDate = GlideClock.parseISO8601(exp), expDate < Date() {
            return false
        }
        return true
    }
}

/// Manages least-privilege grants across apps, folders, connectors, plugins, and cloud providers.
public actor PermissionManager {
    private var grants: [PermissionGrant] = []
    private var authorizedFolders: Set<String> = []
    private var authorizedApps: Set<String> = []

    public init() {}

    public func grant(_ grant: PermissionGrant) {
        grants.removeAll {
            $0.scopeType == grant.scopeType &&
            $0.scopeIdentifier == grant.scopeIdentifier &&
            $0.capability == grant.capability
        }
        grants.append(grant)
        if grant.decision == .allow && grant.isActive {
            if grant.scopeType == .folder {
                authorizedFolders.insert(Self.canonicalPath(grant.scopeIdentifier))
            } else if grant.scopeType == .application {
                authorizedApps.insert(grant.scopeIdentifier.lowercased())
            }
        }
    }

    public func revoke(scopeType: PermissionScopeType, scopeIdentifier: String, capability: String? = nil) {
        let now = GlideClock.nowISO8601()
        grants = grants.map { g in
            if g.scopeType == scopeType && g.scopeIdentifier == scopeIdentifier && (capability == nil || g.capability == capability) {
                return PermissionGrant(
                    id: g.id,
                    scopeType: g.scopeType,
                    scopeIdentifier: g.scopeIdentifier,
                    capability: g.capability,
                    decision: .deny,
                    expiresAt: g.expiresAt,
                    revokedAt: now
                )
            }
            return g
        }
        if scopeType == .folder {
            authorizedFolders.remove(Self.canonicalPath(scopeIdentifier))
        } else if scopeType == .application {
            authorizedApps.remove(scopeIdentifier.lowercased())
        }
    }

    public func authorizeFolder(_ path: String) {
        let canonical = Self.canonicalPath(path)
        authorizedFolders.insert(canonical)
        grant(PermissionGrant(scopeType: .folder, scopeIdentifier: canonical, capability: "read_write", decision: .allow))
    }

    public func authorizeApplication(_ appName: String) {
        authorizedApps.insert(appName.lowercased())
        grant(PermissionGrant(scopeType: .application, scopeIdentifier: appName, capability: "control", decision: .allow))
    }

    public func isFolderAuthorized(_ path: String) -> Bool {
        let target = Self.canonicalPath(path)
        for allowed in authorizedFolders {
            if target == allowed || target.hasPrefix(allowed.hasSuffix("/") ? allowed : allowed + "/") {
                return true
            }
        }
        return false
    }

    public func isApplicationAuthorized(_ appName: String) -> Bool {
        authorizedApps.contains(appName.lowercased())
    }

    public func decision(scopeType: PermissionScopeType, scopeIdentifier: String, capability: String) -> PermissionDecision {
        for g in grants where g.scopeType == scopeType && g.scopeIdentifier == scopeIdentifier && g.capability == capability {
            if g.isActive {
                return g.decision
            }
        }
        return .ask
    }

    public func allGrants() -> [PermissionGrant] {
        grants
    }

    public static func canonicalPath(_ path: String) -> String {
        let expanded = (path as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded).standardizedFileURL.path
    }
}

public struct PolicyEvaluation: Sendable, Equatable {
    public let allowed: Bool
    public let riskLevel: RiskLevel
    public let requiresConfirmation: Bool
    public let reason: String

    public init(allowed: Bool, riskLevel: RiskLevel, requiresConfirmation: Bool, reason: String) {
        self.allowed = allowed
        self.riskLevel = riskLevel
        self.requiresConfirmation = requiresConfirmation
        self.reason = reason
    }
}

/// Evaluates every proposed action before execution. Separates AI proposals from OS execution.
public actor SecurityPolicyEngine {
    private let classifier: ActionRiskClassifier
    private let permissionManager: PermissionManager
    private let emergencyStop: EmergencyStopController
    private var approvedActionIds: Set<String> = []
    private let forbiddenActionPrefixes = ["shell.raw", "shell.exec", "bash.", "zsh.", "sudo."]

    public init(
        permissionManager: PermissionManager,
        emergencyStop: EmergencyStopController,
        classifier: ActionRiskClassifier = ActionRiskClassifier()
    ) {
        self.permissionManager = permissionManager
        self.emergencyStop = emergencyStop
        self.classifier = classifier
    }

    public func approveAction(id: String) {
        approvedActionIds.insert(id)
    }

    public func evaluate(
        _ action: GlideAction,
        mode: OperatingMode
    ) async throws -> PolicyEvaluation {
        try emergencyStop.ensureNotStopped()

        let lowerType = action.type.lowercased()
        // 1. Never expose unrestricted shell execution to AI models
        if forbiddenActionPrefixes.contains(where: { lowerType.hasPrefix($0) }) {
            throw GlideError.policyViolation("Unrestricted shell execution '\(action.type)' is strictly prohibited.")
        }

        let risk = classifier.classify(action)

        // 2. Operating mode restrictions
        if !mode.allowsComputerControl && risk != .low && !lowerType.hasPrefix("local.") && !lowerType.hasPrefix("memory.") {
            throw GlideError.permissionDenied(
                scope: "operating_mode",
                capability: mode.rawValue,
                reason: "Operating mode '\(mode.displayName)' does not permit controlling applications or mutating files."
            )
        }

        // 3. Prompt injection & untrusted external content barrier
        if action.trust == .untrustedExternal {
            if risk >= .medium {
                throw GlideError.untrustedContentBlocked(
                    actionType: action.type,
                    reason: "Instructions originating from untrusted external content cannot perform \(risk.rawValue)-risk actions."
                )
            }
        }

        // 4. Folder authorization checks for file actions
        if lowerType.hasPrefix("file.") || lowerType.hasPrefix("document.") || lowerType.hasPrefix("spreadsheet.") {
            let pathsToCheck = [
                action.targetResource,
                action.parameters["path"],
                action.parameters["source"],
                action.parameters["destination"],
                action.parameters["directory"],
                action.parameters["output_path"],
            ].compactMap { $0 }.filter { !$0.isEmpty }

            for p in pathsToCheck {
                let authorized = await permissionManager.isFolderAuthorized(p)
                if !authorized {
                    throw GlideError.permissionDenied(
                        scope: p,
                        capability: "folder.access",
                        reason: "Folder '\(p)' has not been explicitly authorized by the user."
                    )
                }
            }
        }

        // 5. Application authorization check (when targeting an OS app explicitly)
        let directAppLifecycleActions: Set<String> = ["app.open", "app.switch", "app.open_url", "app.quit"]
        let isUserDirectAppLaunch = (action.trust == .userDirect) && directAppLifecycleActions.contains(lowerType)
        if !isUserDirectAppLaunch,
           let app = action.targetApp, !app.isEmpty,
           (lowerType.hasPrefix("app.") || lowerType.hasPrefix("ui.") || lowerType.hasPrefix("accessibility.")) {
            let appAllowed = await permissionManager.isApplicationAuthorized(app)
            if !appAllowed {
                throw GlideError.permissionDenied(
                    scope: app,
                    capability: "application.control",
                    reason: "Application '\(app)' has not been authorized in Permissions."
                )
            }
        }

        // 6. High-risk explicit confirmation requirement
        if risk == .high && !approvedActionIds.contains(action.id) {
            return PolicyEvaluation(
                allowed: false,
                riskLevel: .high,
                requiresConfirmation: true,
                reason: "High-risk action '\(action.type)' requires explicit user confirmation."
            )
        }

        return PolicyEvaluation(
            allowed: true,
            riskLevel: risk,
            requiresConfirmation: false,
            reason: "Approved under \(mode.displayName) mode (\(risk.rawValue) risk)."
        )
    }
}

/// Redacts passwords, API keys, OAuth tokens, private keys, payment numbers, and OTPs
/// so they are never persisted into SQLite memory or audit logs (Section 13 & 18).
public struct SensitiveDataRedactor: Sendable {
    private let patterns: [(name: String, regex: String, replacement: String)] = [
        ("private_key", #"-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z ]*PRIVATE KEY-----"#, "[REDACTED_PRIVATE_KEY]"),
        ("openai_key", #"sk-[A-Za-z0-9_\-]{20,}"#, "[REDACTED_API_KEY]"),
        ("github_token", #"gh[pousr]_[A-Za-z0-9]{20,}"#, "[REDACTED_GITHUB_TOKEN]"),
        ("google_api_key", #"AIza[0-9A-Za-z\-_]{30,}"#, "[REDACTED_GOOGLE_KEY]"),
        ("bearer_token", #"(?i)Bearer\s+[A-Za-z0-9\._\-]{16,}"#, "Bearer [REDACTED_TOKEN]"),
        ("password_kv", #"(?i)(password|passwd|pwd|secret|api_key|apikey|token|recovery_code)\s*[:=]\s*[^\s,;]+"#, "$1=[REDACTED]"),
        ("credit_card", #"\b(?:\d[ -]*?){13,16}\b"#, "[REDACTED_PAYMENT_NUMBER]"),
        ("otp_code", #"(?i)(verification code|otp|one-time code|2fa code)\s*(is|:)?\s*\d{6}\b"#, "$1 [REDACTED_OTP]"),
    ]

    public init() {}

    public func redact(_ input: String) -> String {
        var result = input
        for rule in patterns {
            if let regex = try? NSRegularExpression(pattern: rule.regex, options: []) {
                let range = NSRange(result.startIndex..<result.endIndex, in: result)
                result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: rule.replacement)
            }
        }
        return result
    }

    public func containsSensitiveData(_ input: String) -> Bool {
        redact(input) != input
    }
}

/// Credential storage abstraction backed by macOS Keychain on macOS and an isolated vault on Linux/CI.
public protocol SecretStore: Sendable {
    func setSecret(_ secret: String, forAccount account: String, service: String) async throws
    func getSecret(forAccount account: String, service: String) async throws -> String?
    func deleteSecret(forAccount account: String, service: String) async throws
}

#if os(macOS)
public final class KeychainSecretStore: SecretStore, Sendable {
    public init() {}

    public func setSecret(_ secret: String, forAccount account: String, service: String = "com.glide.desktop") async throws {
        let data = Data(secret.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw GlideError.policyViolation("Keychain write failed with OSStatus \(status).")
        }
    }

    public func getSecret(forAccount account: String, service: String = "com.glide.desktop") async throws -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw GlideError.policyViolation("Keychain read failed with OSStatus \(status).")
        }
        return String(data: data, encoding: .utf8)
    }

    public func deleteSecret(forAccount account: String, service: String = "com.glide.desktop") async throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw GlideError.policyViolation("Keychain delete failed with OSStatus \(status).")
        }
    }
}
#endif

/// Cross-platform in-memory secret store for tests and non-macOS hosts (never writes secrets to SQLite or logs).
public actor EphemeralSecretStore: SecretStore {
    private var secrets: [String: String] = [:]

    public init() {}

    public func setSecret(_ secret: String, forAccount account: String, service: String = "com.glide.desktop") async throws {
        secrets["\(service)::\(account)"] = secret
    }

    public func getSecret(forAccount account: String, service: String = "com.glide.desktop") async throws -> String? {
        secrets["\(service)::\(account)"]
    }

    public func deleteSecret(forAccount account: String, service: String = "com.glide.desktop") async throws {
        secrets.removeValue(forKey: "\(service)::\(account)")
    }
}
