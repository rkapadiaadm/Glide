import Foundation
import GlideCore
import GlideSecurity
import GlideMemory
import GlideConnectors
import GlideAccessibility
import GlidePerception
import GlidePlugins
import GlidePlanner
import GlideDiagnostics

/// Serializes concurrent access to shared mutable resources (mouse, keyboard, same file/app)
/// while allowing independent tasks/files to execute in parallel (Section 8E).
public actor ResourceLockManager {
    private var activeLocks: Set<String> = []
    private var waiters: [String: [CheckedContinuation<Void, Never>]] = [:]

    public init() {}

    public func withLock<T: Sendable>(resource: String, operation: @Sendable () async throws -> T) async throws -> T {
        let key = resource.lowercased()
        while activeLocks.contains(key) {
            await withCheckedContinuation { continuation in
                waiters[key, default: []].append(continuation)
            }
        }
        activeLocks.insert(key)
        defer {
            activeLocks.remove(key)
            if var queue = waiters[key], !queue.isEmpty {
                let next = queue.removeFirst()
                waiters[key] = queue
                next.resume()
            }
        }
        return try await operation()
    }
}

/// Lifecycle phases emitted by ExecutionEngine so UI overlays (such as the Glide Cursor)
/// can visualize live actions without coupling core execution to AppKit/SwiftUI.
public enum ActionLifecyclePhase: String, Sendable, Equatable {
    case starting
    case succeeded
    case failed
}

/// Performance-First 6-Tier Execution Engine separating AI planning from OS execution,
/// enforcing SecurityPolicyEngine, EmergencyStopController, ResourceLockManager,
/// post-action verification, audit logging, and reversible undo rollback.
public actor ExecutionEngine {
    public typealias LifecycleObserver = @Sendable (GlideAction, ActionLifecyclePhase, ActionResult?) -> Void

    private let policyEngine: SecurityPolicyEngine
    private let emergencyStop: EmergencyStopController
    private let connectors: ConnectorRegistry
    private let accessibility: any AccessibilityProvider
    private let axCache: ValidatedElementCache
    private let perception: ScreenPerceptionEngine
    private let plugins: PluginManager
    private let journal: OperationJournal
    private let audit: AuditRepository
    private let recovery: ErrorRecoveryEngine
    private let checkpointStore: TaskCheckpointStore
    private let locks: ResourceLockManager
    private let monitor: PerformanceMonitor
    private var lifecycleObserver: LifecycleObserver?

    public init(
        policyEngine: SecurityPolicyEngine,
        emergencyStop: EmergencyStopController,
        connectors: ConnectorRegistry,
        accessibility: any AccessibilityProvider,
        axCache: ValidatedElementCache,
        perception: ScreenPerceptionEngine,
        plugins: PluginManager,
        journal: OperationJournal,
        audit: AuditRepository,
        recovery: ErrorRecoveryEngine,
        checkpointStore: TaskCheckpointStore,
        locks: ResourceLockManager = ResourceLockManager(),
        monitor: PerformanceMonitor = PerformanceMonitor()
    ) {
        self.policyEngine = policyEngine
        self.emergencyStop = emergencyStop
        self.connectors = connectors
        self.accessibility = accessibility
        self.axCache = axCache
        self.perception = perception
        self.plugins = plugins
        self.journal = journal
        self.audit = audit
        self.recovery = recovery
        self.checkpointStore = checkpointStore
        self.locks = locks
        self.monitor = monitor
    }

    /// Registers an optional observer invoked on action start, success, and failure.
    public func setLifecycleObserver(_ observer: LifecycleObserver?) {
        self.lifecycleObserver = observer
    }

    /// Executes a single typed action through the full security -> execution -> verification -> journal pipeline.
    public func executeAction(_ action: GlideAction, mode: OperatingMode, taskId: String? = nil, stepId: String? = nil) async throws -> ActionResult {
        let start = GlideClock.monotonicMs()
        try emergencyStop.ensureNotStopped()
        try Task.checkCancellation()

        // Idempotency guard: prevent duplicate execution of already completed side-effects
        if await recovery.hasCompleted(idempotencyKey: action.idempotencyKey) {
            return ActionResult(
                actionId: action.id,
                succeeded: true,
                pathwayUsed: .deterministicLocal,
                summary: "Skipped duplicate execution (idempotency key already verified).",
                durationMs: GlideClock.monotonicMs() - start,
                verified: true
            )
        }

        // 1. Evaluate policy & permissions BEFORE execution
        let evaluation = try await policyEngine.evaluate(action, mode: mode)
        if evaluation.requiresConfirmation {
            _ = try? await audit.recordActionHistory(
                taskId: taskId, stepId: stepId, action: action, risk: evaluation.riskLevel,
                outcome: "denied", pathway: .deterministicLocal, summary: evaluation.reason,
                errorDetails: "confirmation_required", durationMs: GlideClock.monotonicMs() - start, reversible: false
            )
            throw GlideError.confirmationRequired(actionType: action.type, risk: evaluation.riskLevel, reason: evaluation.reason)
        }

        // 2. Resource lock key: serialize competing file/app operations, parallelize independent ones
        let lockKey = action.targetResource ?? action.targetApp ?? "global:\(action.type)"
        let observer = self.lifecycleObserver
        observer?(action, .starting, nil)

        let result: ActionResult
        do {
            result = try await locks.withLock(resource: lockKey) {
                try self.emergencyStop.ensureNotStopped()
                try Task.checkCancellation()
                return try await self.dispatchWithFallback(action: action, retryBudget: 2)
            }
        } catch {
            observer?(action, .failed, nil)
            throw error
        }

        observer?(action, result.succeeded ? .succeeded : .failed, result)

        // 3. Record verified completion, audit log, and undo journal
        await recovery.markCompleted(idempotencyKey: action.idempotencyKey)
        let elapsed = GlideClock.monotonicMs() - start
        await monitor.record(name: "action.\(action.type)", category: "execution", valueMs: elapsed, isWarm: true)

        let historyId = try await audit.recordActionHistory(
            taskId: taskId, stepId: stepId, action: action, risk: evaluation.riskLevel,
            outcome: result.succeeded ? "success" : "failure",
            pathway: result.pathwayUsed, summary: result.summary,
            errorDetails: result.errorMessage, durationMs: elapsed, reversible: result.reversible
        )

        if result.reversible, let rollback = result.rollbackPayload {
            _ = try await journal.record(
                taskId: taskId,
                actionHistoryId: historyId,
                operationType: action.type,
                forwardPayload: action.parameters,
                rollbackPayload: rollback,
                isReversible: true
            )
        }

        return result
    }

    /// Executes an entire DAG GlideTask layer-by-layer (parallel within layers, sequential across dependencies)
    /// with crash-safe checkpoints after every layer and emergency-stop responsiveness.
    public func executeTask(_ initialTask: GlideTask) async throws -> GlideTask {
        var task = initialTask
        task.state = .running
        try await checkpointStore.saveCheckpoint(task: task)

        let layers = try task.executionLayers()
        var completedResults: [String: ActionResult] = [:]

        for (layerIndex, layer) in layers.enumerated() {
            if emergencyStop.isStopped || Task.isCancelled {
                task.state = .cancelled
                task.isCancelled = true
                try await checkpointStore.saveCheckpoint(task: task)
                throw emergencyStop.isStopped ? GlideError.emergencyStopped : GlideError.cancelled
            }

            // Execute independent steps in the same DAG layer concurrently
            let taskMode = task.operatingMode
            let currentTaskId = task.id
            do {
                let layerOutcomes = try await withThrowingTaskGroup(of: (String, ActionResult).self) { group in
                    for step in layer where step.status != .completed {
                        group.addTask {
                            let res = try await self.executeAction(step.action, mode: taskMode, taskId: currentTaskId, stepId: step.id)
                            return (step.id, res)
                        }
                    }
                    var outcomes: [(String, ActionResult)] = []
                    for try await item in group {
                        outcomes.append(item)
                    }
                    return outcomes
                }

                for (stepId, res) in layerOutcomes {
                    completedResults[stepId] = res
                    if let idx = task.steps.firstIndex(where: { $0.id == stepId }) {
                        task.steps[idx].status = res.succeeded ? .completed : .failed
                        task.steps[idx].output = res.output
                        task.steps[idx].errorMessage = res.errorMessage
                    }
                }
                task.currentStepIndex = layerIndex + 1
                task.updatedAt = GlideClock.nowISO8601()
                try await checkpointStore.saveCheckpoint(task: task)
            } catch {
                if case GlideError.emergencyStopped = error {
                    task.state = .cancelled
                    task.isCancelled = true
                } else if case GlideError.confirmationRequired = error {
                    task.state = .waitingForPermission
                } else {
                    task.state = .failed
                }
                task.errorMessage = error.localizedDescription
                task.updatedAt = GlideClock.nowISO8601()
                try await checkpointStore.saveCheckpoint(task: task)
                throw error
            }
        }

        task.state = .completed
        task.updatedAt = GlideClock.nowISO8601()
        try await checkpointStore.saveCheckpoint(task: task)
        return task
    }

    /// Reverses the most recent reversible operation from the SQLite operation journal.
    public func undoLastOperation(taskId: String? = nil) async throws -> String {
        guard let entry = try await journal.latestReversibleEntry(taskId: taskId) else {
            throw GlideError.resourceNotFound("No reversible operation available to undo.")
        }
        let fm = FileManager.default
        let op = entry.rollbackPayload["op"] ?? ""
        switch op {
        case "move_back":
            guard let current = entry.rollbackPayload["current"], let original = entry.rollbackPayload["original"] else {
                throw GlideError.invalidInput("Malformed move_back rollback payload.")
            }
            try fm.moveItem(atPath: current, toPath: original)
        case "batch_move_back":
            let json = entry.rollbackPayload["moves_json"] ?? "[]"
            let pairs = (try? JSONDecoder().decode([[String: String]].self, from: Data(json.utf8))) ?? []
            for pair in pairs.reversed() {
                if let from = pair["from"], let to = pair["to"], fm.fileExists(atPath: to) {
                    try fm.moveItem(atPath: to, toPath: from)
                }
            }
        case "remove_empty_dir":
            if let path = entry.rollbackPayload["path"], fm.fileExists(atPath: path) {
                try fm.removeItem(atPath: path)
            }
        case "delete_created_file":
            if let path = entry.rollbackPayload["path"], fm.fileExists(atPath: path) {
                try fm.removeItem(atPath: path)
            }
        case "restore_backup":
            if let target = entry.rollbackPayload["target"], let backup = entry.rollbackPayload["backup"], fm.fileExists(atPath: backup) {
                if fm.fileExists(atPath: target) { try fm.removeItem(atPath: target) }
                try fm.moveItem(atPath: backup, toPath: target)
            }
        default:
            throw GlideError.invalidInput("Operation '\(entry.operationType)' cannot be automatically undone.")
        }

        try await journal.markRolledBack(id: entry.id)
        try await audit.logEvent(eventType: "journal.undo", actor: "ExecutionEngine", severity: "info", subject: entry.operationType, details: ["journal_id": entry.id])
        return "Successfully undone '\(entry.operationType)' (journal \(entry.id))."
    }

    private func dispatchWithFallback(action: GlideAction, retryBudget: Int) async throws -> ActionResult {
        let sortedPathways = action.preferredPathways.isEmpty ? [.nativeAPI, .deterministicLocal] : action.preferredPathways.sorted()
        var currentPathway = sortedPathways[0]
        var attempt = 0

        while true {
            try emergencyStop.ensureNotStopped()
            do {
                let res = try await executeOnPathway(action, pathway: currentPathway)
                await recovery.recordSuccess(pathway: currentPathway)
                return res
            } catch {
                let decision = await recovery.decideRecovery(
                    for: action,
                    failedPathway: currentPathway,
                    error: error,
                    attempt: attempt,
                    retryBudget: retryBudget
                )
                switch decision {
                case let .fallbackPathway(next):
                    currentPathway = next
                    attempt += 1
                case let .retryAfterDelayMs(ms):
                    attempt += 1
                    try await Task.sleep(nanoseconds: UInt64(ms) * 1_000_000)
                case .askUser, .abort:
                    throw error
                }
            }
        }
    }

    private func executeOnPathway(_ action: GlideAction, pathway: ExecutionPathway) async throws -> ActionResult {
        // Plugin dispatch
        if action.type.hasPrefix("plugin.") {
            guard let pluginId = action.parameters["plugin_id"], let pluginAction = action.parameters["plugin_action"] else {
                throw GlideError.invalidInput("Plugin action requires 'plugin_id' and 'plugin_action'.")
            }
            let start = GlideClock.monotonicMs()
            let resp = try await plugins.invoke(pluginId: pluginId, action: pluginAction, parameters: action.parameters)
            guard resp.ok else {
                throw GlideError.pluginError(resp.error ?? "Plugin invocation failed.")
            }
            return ActionResult(
                actionId: action.id, succeeded: true, pathwayUsed: .nativeAPI,
                summary: "Executed plugin '\(pluginId).\(pluginAction)'.",
                output: resp.output, durationMs: GlideClock.monotonicMs() - start, verified: true
            )
        }

        // Accessibility semantic pathway (Priority 4)
        if pathway == .semanticAccessibility || action.type.hasPrefix("accessibility.") || action.type.hasPrefix("ui.") {
            let start = GlideClock.monotonicMs()
            let app = action.targetApp ?? "Frontmost"
            let role = action.parameters["role"] ?? ""
            let label = action.parameters["label"] ?? ""
            let axAction = action.parameters["ax_action"] ?? "AXPress"

            var target = await axCache.lookup(application: app, expectedWindow: action.parameters["window"], role: role, label: label)
            if target == nil {
                let nodes = try await accessibility.captureTree(application: app, maxDepth: 5)
                await axCache.store(application: app, windowTitle: action.parameters["window"] ?? "", nodes: nodes)
                target = await axCache.lookup(application: app, expectedWindow: action.parameters["window"], role: role, label: label)
            }
            guard let node = target else {
                throw GlideError.executionFailed(pathway: .semanticAccessibility, message: "UI element '\(label)' (\(role)) not found in \(app).")
            }
            let ok = try await accessibility.performAction(elementId: node.id, actionName: axAction, value: action.parameters["value"])
            return ActionResult(
                actionId: action.id, succeeded: ok, pathwayUsed: .semanticAccessibility,
                summary: "Performed \(axAction) on '\(node.label)' (\(node.role)) in \(app).",
                output: ["element_id": node.id, "role": node.role, "label": node.label],
                durationMs: GlideClock.monotonicMs() - start, verified: ok
            )
        }

        // Standardized Application Connectors (Priorities 1, 2, 3, 5)
        if let connector = await connectors.connector(forActionType: action.type) {
            return try await connector.execute(action)
        }

        throw GlideError.executionFailed(pathway: pathway, message: "No connector available for action '\(action.type)' on pathway \(pathway.rawValue).")
    }
}
