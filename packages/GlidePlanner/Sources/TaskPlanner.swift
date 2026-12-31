import Foundation
import GlideCore
import GlideModels
import GlideMemory
import GlideSecurity

/// All 11 required task states (Section 12).
public enum TaskState: String, Codable, CaseIterable, Sendable {
    case created
    case interpreting
    case planning
    case waitingForPermission = "waiting_for_permission"
    case running
    case verifying
    case paused
    case recovering
    case completed
    case failed
    case cancelled
}

public enum StepStatus: String, Codable, Sendable {
    case pending
    case running
    case verifying
    case completed
    case failed
    case skipped
    case cancelled
    case rolledBack = "rolled_back"
}

public struct TaskStep: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let sequenceIndex: Int
    public let title: String
    public let action: GlideAction
    public let dependsOn: [String]
    public let expectedOutcome: String
    public let verificationCondition: String
    public let riskLevel: RiskLevel
    public var status: StepStatus
    public var output: [String: String]?
    public var errorMessage: String?

    public init(
        id: String = UUID().uuidString,
        sequenceIndex: Int,
        title: String,
        action: GlideAction,
        dependsOn: [String] = [],
        expectedOutcome: String = "",
        verificationCondition: String = "",
        riskLevel: RiskLevel = .low,
        status: StepStatus = .pending,
        output: [String: String]? = nil,
        errorMessage: String? = nil
    ) {
        self.id = id
        self.sequenceIndex = sequenceIndex
        self.title = title
        self.action = action
        self.dependsOn = dependsOn
        self.expectedOutcome = expectedOutcome
        self.verificationCondition = verificationCondition
        self.riskLevel = riskLevel
        self.status = status
        self.output = output
        self.errorMessage = errorMessage
    }
}

public struct GlideTask: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let objective: String
    public var state: TaskState
    public let operatingMode: OperatingMode
    public let requiredPermissions: [String]
    public var steps: [TaskStep]
    public var currentStepIndex: Int
    public let riskLevel: RiskLevel
    public let retryBudget: Int
    public var retriesUsed: Int
    public let timeBudgetMs: Int
    public let recoveryStrategy: String
    public var isCancelled: Bool
    public var errorMessage: String?
    public let createdAt: String
    public var updatedAt: String

    public init(
        id: String = UUID().uuidString,
        objective: String,
        state: TaskState = .created,
        operatingMode: OperatingMode = .act,
        requiredPermissions: [String] = [],
        steps: [TaskStep] = [],
        currentStepIndex: Int = 0,
        riskLevel: RiskLevel = .low,
        retryBudget: Int = 3,
        retriesUsed: Int = 0,
        timeBudgetMs: Int = 60_000,
        recoveryStrategy: String = "fallback_then_ask",
        isCancelled: Bool = false,
        errorMessage: String? = nil,
        createdAt: String = GlideClock.nowISO8601(),
        updatedAt: String = GlideClock.nowISO8601()
    ) {
        self.id = id
        self.objective = objective
        self.state = state
        self.operatingMode = operatingMode
        self.requiredPermissions = requiredPermissions
        self.steps = steps
        self.currentStepIndex = currentStepIndex
        self.riskLevel = riskLevel
        self.retryBudget = retryBudget
        self.retriesUsed = retriesUsed
        self.timeBudgetMs = timeBudgetMs
        self.recoveryStrategy = recoveryStrategy
        self.isCancelled = isCancelled
        self.errorMessage = errorMessage
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// Computes topological execution layers for DAG concurrency while detecting dependency cycles.
    public func executionLayers() throws -> [[TaskStep]] {
        let stepMap = Dictionary(uniqueKeysWithValues: steps.map { ($0.id, $0) })
        var inDegree: [String: Int] = [:]
        var dependents: [String: [String]] = [:]

        for s in steps {
            inDegree[s.id] = 0
        }
        for s in steps {
            for dep in s.dependsOn {
                guard stepMap[dep] != nil else { continue }
                inDegree[s.id, default: 0] += 1
                dependents[dep, default: []].append(s.id)
            }
        }

        var remaining = steps.count
        var layers: [[TaskStep]] = []
        var ready = steps.filter { (inDegree[$0.id] ?? 0) == 0 }.sorted { $0.sequenceIndex < $1.sequenceIndex }

        while !ready.isEmpty {
            layers.append(ready)
            remaining -= ready.count
            var nextReady: [TaskStep] = []
            for s in ready {
                for childId in dependents[s.id] ?? [] {
                    inDegree[childId, default: 0] -= 1
                    if inDegree[childId] == 0, let child = stepMap[childId] {
                        nextReady.append(child)
                    }
                }
            }
            ready = nextReady.sorted { $0.sequenceIndex < $1.sequenceIndex }
        }

        guard remaining == 0 else {
            throw GlideError.cycleDetected("Task '\(objective)' contains a circular step dependency.")
        }
        return layers
    }
}

/// Persists task checkpoints to SQLite for crash-safe resumption after application restarts (Section 12 & 17).
public actor TaskCheckpointStore {
    private let database: SQLiteDatabase

    public init(database: SQLiteDatabase) {
        self.database = database
    }

    public func saveTask(_ task: GlideTask) async throws {
        let permsJSON = (try? String(data: JSONEncoder().encode(task.requiredPermissions), encoding: .utf8)) ?? "[]"
        try await database.execute(
            """
            INSERT INTO tasks (id, objective, status, operating_mode, risk_level, required_permissions_json, retry_budget, retries_used, time_budget_ms, recovery_strategy, error_message, created_at, updated_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET status=excluded.status, retries_used=excluded.retries_used, error_message=excluded.error_message, updated_at=excluded.updated_at;
            """,
            parameters: [
                .text(task.id), .text(task.objective), .text(task.state.rawValue),
                .text(task.operatingMode.rawValue), .text(task.riskLevel.rawValue),
                .text(permsJSON), .integer(Int64(task.retryBudget)), .integer(Int64(task.retriesUsed)),
                .integer(Int64(task.timeBudgetMs)), .text(task.recoveryStrategy),
                task.errorMessage.map(SQLiteValue.text) ?? .null,
                .text(task.createdAt), .text(GlideClock.nowISO8601()),
            ]
        )

        for step in task.steps {
            let paramsJSON = (try? String(data: JSONEncoder().encode(step.action.parameters), encoding: .utf8)) ?? "{}"
            let outputJSON = step.output.flatMap { try? String(data: JSONEncoder().encode($0), encoding: .utf8) }
            let pathway = step.action.preferredPathways.first?.rawValue ?? ExecutionPathway.nativeAPI.rawValue
            try await database.execute(
                """
                INSERT INTO task_steps (id, task_id, sequence_index, title, action_type, pathway, parameters_json, expected_outcome, verification_condition, risk_level, idempotency_key, status, output_json, error_message)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET status=excluded.status, output_json=excluded.output_json, error_message=excluded.error_message;
                """,
                parameters: [
                    .text(step.id), .text(task.id), .integer(Int64(step.sequenceIndex)),
                    .text(step.title), .text(step.action.type), .text(pathway),
                    .text(paramsJSON), .text(step.expectedOutcome), .text(step.verificationCondition),
                    .text(step.riskLevel.rawValue), .text(step.action.idempotencyKey),
                    .text(step.status.rawValue),
                    outputJSON.map(SQLiteValue.text) ?? .null,
                    step.errorMessage.map(SQLiteValue.text) ?? .null,
                ]
            )
        }
        for step in task.steps {
            for depId in step.dependsOn where depId != step.id {
                try await database.execute(
                    "INSERT OR IGNORE INTO task_dependencies (step_id, depends_on_step_id) VALUES (?, ?);",
                    parameters: [.text(step.id), .text(depId)]
                )
            }
        }
    }

    public func saveCheckpoint(task: GlideTask) async throws {
        try await saveTask(task)
        let data = try JSONEncoder().encode(task)
        let snapshot = String(data: data, encoding: .utf8) ?? "{}"
        try await database.execute(
            "INSERT INTO task_checkpoints (id, task_id, step_index, state_snapshot_json, created_at) VALUES (?, ?, ?, ?, ?);",
            parameters: [.text(UUID().uuidString), .text(task.id), .integer(Int64(task.currentStepIndex)), .text(snapshot), .text(GlideClock.nowISO8601())]
        )
    }

    public func loadLatestCheckpoint(taskId: String) async throws -> GlideTask? {
        let rows = try await database.query(
            "SELECT state_snapshot_json FROM task_checkpoints WHERE task_id = ? ORDER BY rowid DESC LIMIT 1;",
            parameters: [.text(taskId)]
        )
        guard let json = rows.first?["state_snapshot_json"]?.stringValue else { return nil }
        return try JSONDecoder().decode(GlideTask.self, from: Data(json.utf8))
    }
}

public enum RecoveryDecision: Sendable, Equatable {
    case retryAfterDelayMs(Int)
    case fallbackPathway(ExecutionPathway)
    case askUser(reason: String)
    case abort(reason: String)
}

/// Intelligent Error Recovery Engine with exponential backoff, per-pathway circuit breaker,
/// and strict non-duplication of uncertain external side-effects (Section 17).
public actor ErrorRecoveryEngine {
    private var consecutiveFailuresByPathway: [ExecutionPathway: Int] = [:]
    private var circuitOpenUntilMs: [ExecutionPathway: Double] = [:]
    private var completedIdempotencyKeys: Set<String> = []
    private let circuitThreshold: Int
    private let cooldownMs: Double

    public init(circuitThreshold: Int = 3, cooldownMs: Double = 15_000) {
        self.circuitThreshold = circuitThreshold
        self.cooldownMs = cooldownMs
    }

    public func hasCompleted(idempotencyKey: String) -> Bool {
        completedIdempotencyKeys.contains(idempotencyKey)
    }

    public func markCompleted(idempotencyKey: String) {
        completedIdempotencyKeys.insert(idempotencyKey)
    }

    public func isCircuitOpen(for pathway: ExecutionPathway) -> Bool {
        guard let until = circuitOpenUntilMs[pathway] else { return false }
        if GlideClock.monotonicMs() >= until {
            circuitOpenUntilMs.removeValue(forKey: pathway)
            consecutiveFailuresByPathway[pathway] = 0
            return false
        }
        return true
    }

    public func recordSuccess(pathway: ExecutionPathway) {
        consecutiveFailuresByPathway[pathway] = 0
        circuitOpenUntilMs.removeValue(forKey: pathway)
    }

    public func decideRecovery(
        for action: GlideAction,
        failedPathway: ExecutionPathway,
        error: Error,
        attempt: Int,
        retryBudget: Int
    ) -> RecoveryDecision {
        // Never blindly retry uncertain external side-effects (purchases, emails, form submits)
        if action.isExternalSideEffect {
            return .askUser(reason: "Action '\(action.type)' has external side effects and its outcome is uncertain (\(error.localizedDescription)). Refusing automatic retry to prevent duplication.")
        }

        // Non-recoverable policy/permission/cancellation errors
        if let gErr = error as? GlideError {
            switch gErr {
            case .emergencyStopped, .cancelled, .policyViolation, .untrustedContentBlocked, .localOnlyViolation:
                return .abort(reason: gErr.localizedDescription)
            case .permissionDenied, .confirmationRequired, .resourceAlreadyExists:
                return .askUser(reason: gErr.localizedDescription)
            case .resourceNotFound:
                return .askUser(reason: "Missing resource: \(gErr.localizedDescription)")
            default:
                break
            }
        }

        let failures = (consecutiveFailuresByPathway[failedPathway] ?? 0) + 1
        consecutiveFailuresByPathway[failedPathway] = failures
        if failures >= circuitThreshold {
            circuitOpenUntilMs[failedPathway] = GlideClock.monotonicMs() + cooldownMs
        }

        // Try next safe preferred pathway before retrying the same pathway
        let remainingPathways = action.preferredPathways.filter { $0 > failedPathway && !isCircuitOpen(for: $0) }
        if let nextPathway = remainingPathways.first {
            return .fallbackPathway(nextPathway)
        }

        if attempt < retryBudget && !isCircuitOpen(for: failedPathway) {
            let backoffMs = Int(min(4000.0, 100.0 * pow(2.0, Double(attempt))))
            return .retryAfterDelayMs(backoffMs)
        }

        return .askUser(reason: "Exhausted retry budget (\(retryBudget)) for '\(action.type)': \(error.localizedDescription)")
    }
}

/// Autonomous Task Planner turning natural language requests into typed DAG GlideTasks.
public actor TaskPlanner {
    private let intentEngine: DeterministicIntentEngine
    private let riskClassifier: ActionRiskClassifier
    private let modelRouter: ModelRouter?

    public init(
        intentEngine: DeterministicIntentEngine = DeterministicIntentEngine(),
        riskClassifier: ActionRiskClassifier = ActionRiskClassifier(),
        modelRouter: ModelRouter? = nil
    ) {
        self.intentEngine = intentEngine
        self.riskClassifier = riskClassifier
        self.modelRouter = modelRouter
    }

    public func plan(objective: String, mode: OperatingMode = .act, trust: ContentTrust = .userDirect) async throws -> GlideTask {
        // Priority 1: Zero-LLM deterministic fast-path plan
        if let match = intentEngine.recognize(objective, trust: trust), let action = match.proposedAction {
            let risk = riskClassifier.classify(action)
            let step = TaskStep(
                sequenceIndex: 0,
                title: objective,
                action: action,
                expectedOutcome: "Completed \(action.type)",
                verificationCondition: "verified == true",
                riskLevel: risk
            )
            return GlideTask(
                objective: objective,
                state: .planning,
                operatingMode: mode,
                requiredPermissions: action.targetResource.map { [$0] } ?? [],
                steps: [step],
                riskLevel: risk
            )
        }

        // Priority 2: Structured multi-step heuristic planner for composite tasks (e.g. organize + summary)
        let lower = objective.lowercased()
        if lower.contains("organize") && lower.contains("summary") {
            let path = extractPathToken(from: objective) ?? NSTemporaryDirectory()
            let s1 = TaskStep(
                id: "step_organize",
                sequenceIndex: 0,
                title: "Inspect and organize folder by file type",
                action: GlideAction(
                    type: "file.organize_by_type",
                    targetApp: "Finder",
                    targetResource: path,
                    parameters: ["path": path],
                    preferredPathways: [.nativeAPI],
                    trust: trust
                ),
                expectedOutcome: "Files organized into type subdirectories without overwrites",
                verificationCondition: "moved_count verified",
                riskLevel: .medium
            )
            let summaryPath = (path as NSString).appendingPathComponent("organization_summary.md")
            let s2 = TaskStep(
                id: "step_summary",
                sequenceIndex: 1,
                title: "Write organization summary",
                action: GlideAction(
                    type: "document.write",
                    targetApp: "TextEdit",
                    targetResource: summaryPath,
                    parameters: ["path": summaryPath, "content": "# Folder Organization Summary\nCompleted for \(path)\n", "allow_overwrite": "true"],
                    preferredPathways: [.nativeAPI],
                    trust: trust
                ),
                dependsOn: ["step_organize"],
                expectedOutcome: "Summary markdown written",
                verificationCondition: "file exists",
                riskLevel: .medium
            )
            return GlideTask(
                objective: objective,
                state: .planning,
                operatingMode: mode,
                requiredPermissions: [path],
                steps: [s1, s2],
                riskLevel: .medium
            )
        }

        // Priority 3: Route through AI Model Router for structured JSON multi-step tool planning (skip in pure Ask mode)
        if mode != .ask, let router = modelRouter {
            let safeObjective = String(objective.prefix(16_000))
            let systemPrompt = """
            You are Glide's Task Planner. If the user is requesting desktop actions, convert the request into a JSON object:
            {"steps":[{"id":"s1","title":"...","action_type":"app.open|app.open_url|app.quit|file.create_folder|document.write|spreadsheet.write|reminders.create|calendar.create_event|local.calculate","target_app":"Finder","target_resource":"...","parameters":{},"depends_on":[]}]}
            Parameter hints: app.open/app.quit use {"app_name":"Notes"}; app.open_url uses {"url":"https://..."} (and optional "app_name":"Google Chrome" when the user specifies a browser) to open websites in the user's real browser or local file:// folders in Finder.
            If the user is asking a general question that requires no computer actions, return {"steps":[]}.
            Never emit raw shell commands. Return valid JSON only.
            """
            let req = InferenceRequest(
                messages: [
                    InferenceMessage(role: "system", content: systemPrompt),
                    InferenceMessage(role: "user", content: safeObjective),
                ],
                requiredTier: .tier2LocalReasoning,
                operatingMode: mode
            )
            // Always validate routing policy (e.g. Local-Only / Private mode)
            _ = try await router.route(req)
            // If a local or authorized cloud provider is actively registered, invoke and parse typed DAG steps
            if let llmResp = try? await router.infer(req),
               let parsedTask = Self.parseStructuredLLMPlan(
                   rawText: llmResp.content,
                   objective: safeObjective,
                   mode: mode,
                   trust: trust,
                   riskClassifier: riskClassifier
               ) {
                return parsedTask
            }
        }

        // Default safe informational step in ASK mode or unrecognized complex request
        return GlideTask(
            objective: String(objective.prefix(16_000)),
            state: .planning,
            operatingMode: mode,
            steps: [],
            riskLevel: .low
        )
    }

    private struct LLMPlanStepDTO: Decodable {
        let id: String?
        let title: String
        let action_type: String
        let target_app: String?
        let target_resource: String?
        let parameters: [String: String]?
        let depends_on: [String]?
    }

    private struct LLMPlanEnvelopeDTO: Decodable {
        let steps: [LLMPlanStepDTO]
    }

    public static func parseStructuredLLMPlan(
        rawText: String,
        objective: String,
        mode: OperatingMode,
        trust: ContentTrust,
        riskClassifier: ActionRiskClassifier = ActionRiskClassifier()
    ) -> GlideTask? {
        // Strip optional ```json ... ``` fences
        var candidate = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        if let firstBrace = candidate.firstIndex(of: "{"), let lastBrace = candidate.lastIndex(of: "}") {
            candidate = String(candidate[firstBrace...lastBrace])
        }
        guard let data = candidate.data(using: .utf8),
              let envelope = try? JSONDecoder().decode(LLMPlanEnvelopeDTO.self, from: data),
              !envelope.steps.isEmpty else {
            return nil
        }

        var steps: [TaskStep] = []
        var maxRisk: RiskLevel = .low
        var reqPerms: [String] = []
        for (idx, dto) in envelope.steps.prefix(25).enumerated() {
            // Route LLM-emitted browser.open_url to native app.open_url so websites open visibly in the user's browser
            let normalizedType = dto.action_type == "browser.open_url" ? "app.open_url" : dto.action_type
            var normalizedParams = dto.parameters ?? [:]
            if normalizedType == "app.open_url", normalizedParams["app_name"] == nil,
               let targetApp = dto.target_app, !targetApp.isEmpty, targetApp != "Finder" {
                normalizedParams["app_name"] = targetApp
            }
            let action = GlideAction(
                type: normalizedType,
                targetApp: dto.target_app,
                targetResource: dto.target_resource,
                parameters: normalizedParams,
                preferredPathways: [.nativeAPI, .deterministicLocal, .browserDOM, .semanticAccessibility],
                trust: trust
            )
            let risk = riskClassifier.classify(action)
            if risk > maxRisk { maxRisk = risk }
            if let res = dto.target_resource, !res.isEmpty { reqPerms.append(res) }
            steps.append(TaskStep(
                id: dto.id ?? "llm_step_\(idx)",
                sequenceIndex: idx,
                title: dto.title,
                action: action,
                dependsOn: dto.depends_on ?? [],
                expectedOutcome: "Verified \(normalizedType)",
                verificationCondition: "verified == true",
                riskLevel: risk
            ))
        }

        let task = GlideTask(
            objective: objective,
            state: .planning,
            operatingMode: mode,
            requiredPermissions: Array(Set(reqPerms)).sorted(),
            steps: steps,
            riskLevel: maxRisk
        )
        // Reject cyclic DAG plans proposed by LLM
        guard (try? task.executionLayers()) != nil else { return nil }
        return task
    }

    private func extractPathToken(from text: String) -> String? {
        for token in text.split(separator: " ") {
            let s = String(token).trimmingCharacters(in: CharacterSet(charactersIn: ".,'\""))
            if s.hasPrefix("/") || s.hasPrefix("~/") {
                return s
            }
        }
        return nil
    }
}
