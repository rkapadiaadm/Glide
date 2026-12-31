import Foundation
import GlideCore
import GlideSecurity
import GlideMemory
import GlideModels
import GlideVoice
import GlideAccessibility
import GlidePerception
import GlideConnectors
import GlidePlugins
import GlidePlanner
import GlideExecutor
import GlideWorkflows
import GlideScheduler
import GlideDiagnostics

public struct CommandExecutionOutcome: Sendable, Equatable {
    public let status: String // "completed", "needs_confirmation", "stopped", "mode_switched", "memory_updated", "error"
    public let summary: String
    public let latencyMs: Double
    public let pendingConfirmationAction: GlideAction?
    public let pendingConfirmationRisk: RiskLevel?
    public let newOperatingMode: OperatingMode?
}

public struct LocalRuntimeProbe: Codable, Sendable, Equatable {
    public let name: String
    public let baseURL: String
    public let reachable: Bool
}

/// Complete, end-to-end production runtime wiring all 15 Glide subsystems around persistent SQLite storage.
/// Shared directly by the native macOS SwiftUI `GlideApp`, `GlideCLI`, and automated E2E tests.
public actor GlideRuntime {
    public let database: SQLiteDatabase
    public let hardware: HardwareProfile
    public nonisolated let emergencyStop: EmergencyStopController
    public let permissionManager: PermissionManager
    public let permissionStore: PermissionPersistenceStore
    public let policyEngine: SecurityPolicyEngine
    public let secretStore: any SecretStore
    public let memoryEngine: MemoryEngine
    public let journal: OperationJournal
    public let audit: AuditRepository
    public let settings: SettingsStore
    public let contextManager: ContextManager
    public let modelRouter: ModelRouter
    public let localModelManager: LocalModelManager
    public let voiceCoordinator: StreamingTranscriptCoordinator
    public let vad: VoiceActivityDetector
    public let accessibility: any AccessibilityProvider
    public let axCache: ValidatedElementCache
    public let perception: ScreenPerceptionEngine
    public let connectors: ConnectorRegistry
    public let browserConnector: BrowserAutomationConnector
    public let pluginManager: PluginManager
    public let recoveryEngine: ErrorRecoveryEngine
    public let checkpointStore: TaskCheckpointStore
    public let planner: TaskPlanner
    public let executor: ExecutionEngine
    public let workflowEngine: WorkflowEngine
    public let recorder: TeachGlideRecorder
    public let scheduler: WorkflowScheduler
    public let performanceMonitor: PerformanceMonitor
    public let intentEngine: DeterministicIntentEngine

    public private(set) var operatingMode: OperatingMode = .act
    private var pendingHighRiskActions: [String: GlideAction] = [:]

    public init(
        databasePath: String,
        browserBridgePath: String,
        pimDirectory: String = NSTemporaryDirectory() + "/glide_pim",
        repoRoot: String? = nil,
        useNativeEventKit: Bool = true
    ) async throws {
        let backupPath = databasePath == ":memory:" ? nil : "\(databasePath).bak"
        let (db, _) = try await GlideDatabaseMigrations.openWithCorruptionRecovery(
            path: databasePath,
            backupPath: backupPath,
            repoRoot: repoRoot
        )
        self.database = db
        self.hardware = HardwareDetector().detect()
        self.emergencyStop = EmergencyStopController()
        self.permissionManager = PermissionManager()
        self.permissionStore = PermissionPersistenceStore(database: db)
        self.policyEngine = SecurityPolicyEngine(permissionManager: permissionManager, emergencyStop: emergencyStop)

        #if os(macOS)
        self.secretStore = KeychainSecretStore()
        self.accessibility = MacOSAccessibilityProvider()
        #else
        self.secretStore = EphemeralSecretStore()
        self.accessibility = InMemoryAccessibilityProvider()
        #endif

        self.memoryEngine = MemoryEngine(database: db)
        self.journal = OperationJournal(database: db)
        self.audit = AuditRepository(database: db)
        self.settings = SettingsStore(database: db)
        self.contextManager = ContextManager()
        self.modelRouter = ModelRouter(hardware: hardware, routingMode: .localPreferred)
        self.localModelManager = LocalModelManager()
        self.voiceCoordinator = StreamingTranscriptCoordinator()
        self.vad = VoiceActivityDetector()
        self.axCache = ValidatedElementCache()
        self.perception = ScreenPerceptionEngine(accessibility: accessibility, cache: axCache)
        self.browserConnector = BrowserAutomationConnector(bridgeScriptPath: browserBridgePath)
        self.connectors = ConnectorRegistry(defaultConnectors: [
            FinderFileConnector(),
            TextEditDocumentConnector(),
            SpreadsheetCSVConnector(),
            CalendarRemindersConnector(localStoreDirectory: pimDirectory, useNativeEventKit: useNativeEventKit),
            AutodeskFusionConnector(),
            BlenderConnector(),
            VideoEditingConnector(),
            AppleScriptShortcutsConnector(),
            browserConnector,
            NativeAppControlConnector(),
        ])
        self.pluginManager = PluginManager(permissionManager: permissionManager)
        self.recoveryEngine = ErrorRecoveryEngine()
        self.checkpointStore = TaskCheckpointStore(database: db)
        self.intentEngine = DeterministicIntentEngine()
        self.planner = TaskPlanner(intentEngine: intentEngine, modelRouter: modelRouter)
        self.performanceMonitor = PerformanceMonitor()
        self.executor = ExecutionEngine(
            policyEngine: policyEngine,
            emergencyStop: emergencyStop,
            connectors: connectors,
            accessibility: accessibility,
            axCache: axCache,
            perception: perception,
            plugins: pluginManager,
            journal: journal,
            audit: audit,
            recovery: recoveryEngine,
            checkpointStore: checkpointStore,
            monitor: performanceMonitor
        )
        self.workflowEngine = WorkflowEngine(executor: executor, database: db)
        self.recorder = TeachGlideRecorder()
        self.scheduler = WorkflowScheduler(workflowEngine: workflowEngine, database: db)

        // Hydrate persisted permissions, workflows, scheduled jobs, and AI routing settings from SQLite across restarts
        try? await permissionStore.hydrate(into: permissionManager)
        try? await workflowEngine.loadFromDatabase()
        try? await scheduler.loadFromDatabase()

        if let savedRoutingStr = try? await settings.get(String.self, forKey: "routing_mode"),
           let savedRouting = ModelRoutingMode(rawValue: savedRoutingStr) {
            await modelRouter.setRoutingMode(savedRouting)
        }
        if let savedGeminiModel = try? await settings.get(String.self, forKey: "gemini_model_id"),
           !savedGeminiModel.isEmpty {
            await modelRouter.setCloudModelId(savedGeminiModel)
        }
        // Automatically register Google Gemini if a Keychain key (or GEMINI_API_KEY env var) is present
        let existingKey = (try? await secretStore.getSecret(
            forAccount: GeminiInteractionsProvider.defaultKeychainAccount,
            service: "com.glide.desktop"
        ))?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let existingKey, !existingKey.isEmpty {
            await modelRouter.registerProvider(GeminiInteractionsProvider(secretStore: secretStore))
        } else if let envKey = ProcessInfo.processInfo.environment["GEMINI_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !envKey.isEmpty {
            try? await secretStore.setSecret(envKey, forAccount: GeminiInteractionsProvider.defaultKeychainAccount, service: "com.glide.desktop")
            await modelRouter.registerProvider(GeminiInteractionsProvider(secretStore: secretStore))
        }
    }

    public func setOperatingMode(_ mode: OperatingMode) async {
        self.operatingMode = mode
        await contextManager.setOperatingMode(mode)
        try? await settings.set(mode.rawValue, forKey: "operating_mode")
        try? await audit.logEvent(eventType: "mode.switch", actor: "user", severity: "info", subject: mode.rawValue)
    }

    public func setRoutingMode(_ mode: ModelRoutingMode) async {
        await modelRouter.setRoutingMode(mode)
        try? await settings.set(mode.rawValue, forKey: "routing_mode")
        try? await audit.logEvent(eventType: "model.routing_mode", actor: "user", severity: "info", subject: mode.rawValue)
    }

    /// Saves a Google Gemini API key securely into Keychain (never SQLite), registers `GeminiInteractionsProvider`,
    /// persists the selected model ID, and optionally updates the routing mode.
    public func configureGemini(
        apiKey: String? = nil,
        modelId: String = "gemini-helium",
        switchRoutingMode: ModelRoutingMode? = nil
    ) async throws {
        if let rawKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !rawKey.isEmpty {
            try await secretStore.setSecret(
                rawKey,
                forAccount: GeminiInteractionsProvider.defaultKeychainAccount,
                service: "com.glide.desktop"
            )
        }
        let stored = try await secretStore.getSecret(
            forAccount: GeminiInteractionsProvider.defaultKeychainAccount,
            service: "com.glide.desktop"
        )?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let stored, !stored.isEmpty else {
            throw GlideError.invalidInput("Please enter a valid Google Gemini API key from https://aistudio.google.com/apikey.")
        }

        await modelRouter.registerProvider(GeminiInteractionsProvider(secretStore: secretStore))
        await modelRouter.setCloudModelId(modelId)
        try? await settings.set(modelId, forKey: "gemini_model_id")
        if let switchRoutingMode {
            await setRoutingMode(switchRoutingMode)
        }
        try? await audit.logEvent(eventType: "model.gemini_configured", actor: "user", severity: "info", subject: modelId)
    }

    public func disconnectGemini() async throws {
        try await secretStore.deleteSecret(
            forAccount: GeminiInteractionsProvider.defaultKeychainAccount,
            service: "com.glide.desktop"
        )
        await modelRouter.unregisterProvider(providerId: GeminiInteractionsProvider.defaultProviderId)
        try? await audit.logEvent(eventType: "model.gemini_disconnected", actor: "user", severity: "info", subject: "google_gemini")
    }

    public func isGeminiConfigured() async -> Bool {
        let hasKey = ((try? await secretStore.getSecret(
            forAccount: GeminiInteractionsProvider.defaultKeychainAccount,
            service: "com.glide.desktop"
        ))?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
        guard hasKey else { return false }
        return await modelRouter.hasCloudProvider()
    }

    public func testGeminiConnection() async throws -> InferenceResponse {
        let provider = GeminiInteractionsProvider(secretStore: secretStore)
        let modelId = await modelRouter.currentCloudModelId()
        return try await provider.generate(
            modelId: modelId,
            request: InferenceRequest(
                messages: [InferenceMessage(role: "user", content: "Reply with exactly: Glide Gemini Ready")],
                requiredTier: .tier4CloudAdvanced,
                operatingMode: .ask,
                maxTokens: 2048,
                temperature: 0.0
            )
        )
    }

    public func authorizeFolder(_ path: String) async {
        let canonical = PermissionManager.canonicalPath(path)
        await permissionManager.authorizeFolder(canonical)
        let grant = PermissionGrant(scopeType: .folder, scopeIdentifier: canonical, capability: "read_write", decision: .allow)
        try? await permissionStore.saveGrant(grant)
        try? await audit.logEvent(eventType: "permission.folder_allow", actor: "user", severity: "info", subject: canonical)
    }

    public func authorizeApplication(_ appName: String) async {
        await permissionManager.authorizeApplication(appName)
        let grant = PermissionGrant(scopeType: .application, scopeIdentifier: appName, capability: "control", decision: .allow)
        try? await permissionStore.saveGrant(grant)
        try? await audit.logEvent(eventType: "permission.app_allow", actor: "user", severity: "info", subject: appName)
    }

    public func revokePermission(scopeType: PermissionScopeType, scopeIdentifier: String, capability: String) async {
        await permissionManager.revoke(scopeType: scopeType, scopeIdentifier: scopeIdentifier, capability: capability)
        let revoked = PermissionGrant(scopeType: scopeType, scopeIdentifier: scopeIdentifier, capability: capability, decision: .deny, revokedAt: GlideClock.nowISO8601())
        try? await permissionStore.saveGrant(revoked)
        try? await audit.logEvent(eventType: "permission.revoke", actor: "user", severity: "security", subject: "\(scopeType.rawValue):\(scopeIdentifier)")
    }

    /// Creates a versioned, token-authenticated local IPC router bound directly to this runtime.
    public func makeAuthenticatedIPCRouter(sessionToken: String = GlideIPCRouter.generateSessionToken()) async -> GlideIPCRouter {
        let router = GlideIPCRouter(sessionToken: sessionToken)
        await router.register(method: "ping") { _ in
            ["status": "ok", "version": "1.0.0-rc1"]
        }
        await router.register(method: "hardware") { [hardware] _ in
            [
                "os": hardware.osName,
                "arch": hardware.architecture,
                "cpu": hardware.cpuBrand,
                "memory_tier": hardware.memoryTier.rawValue,
                "ram_gb": String(format: "%.1f", hardware.totalRAMGB),
            ]
        }
        await router.register(method: "command") { [weak self] params in
            guard let self else { throw GlideError.cancelled }
            let text = params["text"] ?? ""
            let outcome = await self.handleUserCommand(text)
            return [
                "status": outcome.status,
                "summary": outcome.summary,
                "latency_ms": String(format: "%.3f", outcome.latencyMs),
            ]
        }
        await router.register(method: "memory.search") { [weak self] params in
            guard let self else { throw GlideError.cancelled }
            let q = params["query"] ?? ""
            let hits = try await self.memoryEngine.search(query: q, limit: 10)
            let joined = hits.map { "\($0.record.key): \($0.record.content)" }.joined(separator: "\n")
            return ["count": "\(hits.count)", "results": joined]
        }
        await router.register(method: "emergency_stop") { [weak self] _ in
            guard let self else { throw GlideError.cancelled }
            let ms = self.emergencyStop.trigger(reason: "IPC emergency stop")
            return ["stopped": "true", "latency_ms": String(format: "%.3f", ms)]
        }
        return router
    }

    /// Probes common local OpenAI-compatible inference servers (SwiftLM/MLX, Ollama, llama-server) without cloud traffic.
    public func probeLocalInferenceServers() async -> [LocalRuntimeProbe] {
        let targets: [(String, String)] = [
            ("MLX / SwiftLM Local", "http://127.0.0.1:8000/v1"),
            ("llama.cpp (llama-server)", "http://127.0.0.1:8080/v1"),
            ("Ollama OpenAI API", "http://127.0.0.1:11434/v1"),
        ]
        var results: [LocalRuntimeProbe] = []
        for (name, urlStr) in targets {
            guard let url = URL(string: urlStr) else { continue }
            let provider = OpenAICompatibleProvider(providerId: name, isLocal: true, baseURL: url)
            let ok = await provider.isAvailable()
            if ok {
                await modelRouter.registerProvider(provider)
            }
            results.append(LocalRuntimeProbe(name: name, baseURL: urlStr, reachable: ok))
        }
        return results
    }

    /// Processes a user text or transcribed voice command through Intent -> Memory/Planner -> Policy -> Execution.
    public func handleUserCommand(_ input: String, trust: ContentTrust = .userDirect) async -> CommandExecutionOutcome {
        let start = GlideClock.monotonicMs()
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return CommandExecutionOutcome(status: "error", summary: "Empty command.", latencyMs: 0, pendingConfirmationAction: nil, pendingConfirmationRisk: nil, newOperatingMode: nil)
        }

        if operatingMode.allowsPersistentMemory {
            await contextManager.appendTurn(role: "user", content: trimmed, trust: trust)
        }

        // Fast-path deterministic intent recognition (<20ms, zero LLM calls)
        if let match = intentEngine.recognize(trimmed, trust: trust) {
            switch match.intent {
            case .emergencyStop:
                let stopMs = emergencyStop.trigger(reason: "Voice/Text stop command")
                return CommandExecutionOutcome(
                    status: "stopped",
                    summary: "Emergency Stop engaged in \(String(format: "%.2f", stopMs)) ms.",
                    latencyMs: GlideClock.monotonicMs() - start,
                    pendingConfirmationAction: nil,
                    pendingConfirmationRisk: nil,
                    newOperatingMode: nil
                )

            case let .switchMode(newMode):
                await setOperatingMode(newMode)
                return CommandExecutionOutcome(
                    status: "mode_switched",
                    summary: "Switched to \(newMode.displayName) mode.",
                    latencyMs: GlideClock.monotonicMs() - start,
                    pendingConfirmationAction: nil,
                    pendingConfirmationRisk: nil,
                    newOperatingMode: newMode
                )

            case .undoLastChange:
                do {
                    let msg = try await executor.undoLastOperation()
                    return CommandExecutionOutcome(status: "completed", summary: msg, latencyMs: GlideClock.monotonicMs() - start, pendingConfirmationAction: nil, pendingConfirmationRisk: nil, newOperatingMode: nil)
                } catch {
                    return CommandExecutionOutcome(status: "error", summary: error.localizedDescription, latencyMs: GlideClock.monotonicMs() - start, pendingConfirmationAction: nil, pendingConfirmationRisk: nil, newOperatingMode: nil)
                }

            case let .rememberPreference(statement):
                do {
                    let rec = try await memoryEngine.remember(
                        category: .preference,
                        key: "user_preference_\(abs(statement.hashValue))",
                        content: statement,
                        projectId: await contextManager.currentProject(),
                        operatingMode: operatingMode
                    )
                    return CommandExecutionOutcome(status: "memory_updated", summary: "Remembered preference (v\(rec.version)): \(statement)", latencyMs: GlideClock.monotonicMs() - start, pendingConfirmationAction: nil, pendingConfirmationRisk: nil, newOperatingMode: nil)
                } catch {
                    return CommandExecutionOutcome(status: "error", summary: error.localizedDescription, latencyMs: GlideClock.monotonicMs() - start, pendingConfirmationAction: nil, pendingConfirmationRisk: nil, newOperatingMode: nil)
                }

            case let .forgetInformation(query):
                do {
                    let hits = try await memoryEngine.search(query: query, projectId: await contextManager.currentProject(), limit: 5)
                    for hit in hits {
                        try await memoryEngine.deleteMemory(id: hit.record.id)
                    }
                    return CommandExecutionOutcome(status: "memory_updated", summary: "Forgot \(hits.count) matching memory item(s) for '\(query)'.", latencyMs: GlideClock.monotonicMs() - start, pendingConfirmationAction: nil, pendingConfirmationRisk: nil, newOperatingMode: nil)
                } catch {
                    return CommandExecutionOutcome(status: "error", summary: error.localizedDescription, latencyMs: GlideClock.monotonicMs() - start, pendingConfirmationAction: nil, pendingConfirmationRisk: nil, newOperatingMode: nil)
                }

            default:
                break
            }
        }

        // Plan & Execute through TaskPlanner -> SecurityPolicyEngine -> ExecutionEngine
        do {
            let task = try await planner.plan(objective: trimmed, mode: operatingMode, trust: trust)
            if task.steps.isEmpty {
                // Attempt routed LLM inference if a local or authorized cloud provider (e.g. Google Gemini) is registered
                do {
                    let response = try await modelRouter.infer(InferenceRequest(
                        messages: [
                            InferenceMessage(role: "system", content: "You are Glide, a fast, privacy-first desktop AI assistant. Give clear, concise, helpful responses."),
                            InferenceMessage(role: "user", content: trimmed),
                        ],
                        requiredTier: .tier2LocalReasoning,
                        operatingMode: operatingMode,
                        maxTokens: 2048
                    ))
                    return CommandExecutionOutcome(
                        status: "completed",
                        summary: response.content,
                        latencyMs: GlideClock.monotonicMs() - start,
                        pendingConfirmationAction: nil,
                        pendingConfirmationRisk: nil,
                        newOperatingMode: nil
                    )
                } catch {
                    return CommandExecutionOutcome(
                        status: "error",
                        summary: "No AI model active (\(error.localizedDescription)). Configure Google Gemini in AI Models (Hybrid / Cloud Preferred) or start a local Ollama/MLX server.",
                        latencyMs: GlideClock.monotonicMs() - start,
                        pendingConfirmationAction: nil,
                        pendingConfirmationRisk: nil,
                        newOperatingMode: nil
                    )
                }
            }

            // Record into Teach Glide if recording is active
            if await recorder.currentState() == .recording {
                for step in task.steps {
                    await recorder.record(RecordedSemanticEvent(
                        actionType: step.action.type,
                        targetApp: step.action.targetApp,
                        targetResource: step.action.targetResource,
                        parameters: step.action.parameters
                    ))
                }
            }

            let finished = try await executor.executeTask(task)
            let summary = finished.steps.compactMap { $0.output?["result"] ?? $0.title }.joined(separator: " | ")
            return CommandExecutionOutcome(
                status: "completed",
                summary: "Completed: \(summary)",
                latencyMs: GlideClock.monotonicMs() - start,
                pendingConfirmationAction: nil,
                pendingConfirmationRisk: nil,
                newOperatingMode: nil
            )
        } catch let GlideError.confirmationRequired(_, risk, reason) {
            // Find the high-risk action so the UI can show Approve Once / Deny
            if let task = try? await planner.plan(objective: trimmed, mode: operatingMode, trust: trust),
               let highAction = task.steps.first?.action {
                pendingHighRiskActions[highAction.id] = highAction
                return CommandExecutionOutcome(
                    status: "needs_confirmation",
                    summary: reason,
                    latencyMs: GlideClock.monotonicMs() - start,
                    pendingConfirmationAction: highAction,
                    pendingConfirmationRisk: risk,
                    newOperatingMode: nil
                )
            }
            return CommandExecutionOutcome(status: "needs_confirmation", summary: reason, latencyMs: GlideClock.monotonicMs() - start, pendingConfirmationAction: nil, pendingConfirmationRisk: risk, newOperatingMode: nil)
        } catch {
            return CommandExecutionOutcome(
                status: "error",
                summary: error.localizedDescription,
                latencyMs: GlideClock.monotonicMs() - start,
                pendingConfirmationAction: nil,
                pendingConfirmationRisk: nil,
                newOperatingMode: nil
            )
        }
    }

    /// Approves and executes a previously gated high-risk action after explicit user confirmation.
    public func confirmAndExecute(actionId: String) async -> CommandExecutionOutcome {
        let start = GlideClock.monotonicMs()
        guard let action = pendingHighRiskActions.removeValue(forKey: actionId) else {
            return CommandExecutionOutcome(status: "error", summary: "Pending action not found or already resolved.", latencyMs: 0, pendingConfirmationAction: nil, pendingConfirmationRisk: nil, newOperatingMode: nil)
        }
        await policyEngine.approveAction(id: action.id)
        do {
            let res = try await executor.executeAction(action, mode: operatingMode)
            return CommandExecutionOutcome(status: "completed", summary: res.summary, latencyMs: GlideClock.monotonicMs() - start, pendingConfirmationAction: nil, pendingConfirmationRisk: nil, newOperatingMode: nil)
        } catch {
            return CommandExecutionOutcome(status: "error", summary: error.localizedDescription, latencyMs: GlideClock.monotonicMs() - start, pendingConfirmationAction: nil, pendingConfirmationRisk: nil, newOperatingMode: nil)
        }
    }

    public func denyPendingAction(actionId: String) {
        pendingHighRiskActions.removeValue(forKey: actionId)
    }

    public func shutdown() async {
        await browserConnector.shutdown()
    }
}
