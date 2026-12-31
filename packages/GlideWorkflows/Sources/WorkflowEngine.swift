import Foundation
import GlideCore
import GlidePlanner
import GlideExecutor
import GlideMemory
import GlideSecurity

public struct WorkflowStepDefinition: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let title: String
    public let actionType: String
    public let targetApp: String?
    public let targetResourceTemplate: String?
    public let parameterTemplates: [String: String]
    public let conditionVariable: String?
    public let conditionEquals: String?
    public let maxIterations: Int

    public init(
        id: String = UUID().uuidString,
        title: String,
        actionType: String,
        targetApp: String? = nil,
        targetResourceTemplate: String? = nil,
        parameterTemplates: [String: String] = [:],
        conditionVariable: String? = nil,
        conditionEquals: String? = nil,
        maxIterations: Int = 1
    ) {
        self.id = id
        self.title = title
        self.actionType = actionType
        self.targetApp = targetApp
        self.targetResourceTemplate = targetResourceTemplate
        self.parameterTemplates = parameterTemplates
        self.conditionVariable = conditionVariable
        self.conditionEquals = conditionEquals
        self.maxIterations = max(1, min(maxIterations, 100)) // Hard upper loop bound (Section 19D)
    }
}

public struct WorkflowDefinition: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public var name: String
    public var description: String
    public var version: Int
    public var variables: [String: String] // default values
    public var steps: [WorkflowStepDefinition]
    public var validated: Bool
    public let createdFrom: String // "studio", "teach_glide", "compiled_task"

    public init(
        id: String = UUID().uuidString,
        name: String,
        description: String = "",
        version: Int = 1,
        variables: [String: String] = [:],
        steps: [WorkflowStepDefinition],
        validated: Bool = false,
        createdFrom: String = "studio"
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.version = version
        self.variables = variables
        self.steps = steps
        self.validated = validated
        self.createdFrom = createdFrom
    }
}

public struct WorkflowRunTrace: Codable, Sendable {
    public let workflowId: String
    public let succeeded: Bool
    public let stepResults: [ActionResult]
    public let durationMs: Double
}

/// Executes parameterized workflows with variable interpolation, conditional branches, bounded loops, and persistence.
public actor WorkflowEngine {
    private let executor: ExecutionEngine
    private let database: SQLiteDatabase
    private var workflows: [String: WorkflowDefinition] = [:]

    public init(executor: ExecutionEngine, database: SQLiteDatabase) {
        self.executor = executor
        self.database = database
    }

    public func save(_ workflow: WorkflowDefinition) async throws {
        workflows[workflow.id] = workflow
        let now = GlideClock.nowISO8601()
        try await database.execute(
            """
            INSERT INTO workflows (id, name, description, current_version, created_from, created_at, updated_at)
            VALUES (?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET name=excluded.name, description=excluded.description, current_version=excluded.current_version, updated_at=excluded.updated_at;
            """,
            parameters: [.text(workflow.id), .text(workflow.name), .text(workflow.description), .integer(Int64(workflow.version)), .text(workflow.createdFrom), .text(now), .text(now)]
        )
        let defJSON = String(data: try JSONEncoder().encode(workflow), encoding: .utf8) ?? "{}"
        let varsJSON = String(data: try JSONEncoder().encode(workflow.variables), encoding: .utf8) ?? "{}"
        try await database.execute(
            """
            INSERT OR REPLACE INTO workflow_versions (id, workflow_id, version_number, definition_json, variables_schema_json, validated, created_at)
            VALUES (?, ?, ?, ?, ?, ?, ?);
            """,
            parameters: [.text("\(workflow.id)_v\(workflow.version)"), .text(workflow.id), .integer(Int64(workflow.version)), .text(defJSON), .text(varsJSON), .integer(workflow.validated ? 1 : 0), .text(now)]
        )
    }

    public func loadFromDatabase() async throws {
        let rows = try await database.query(
            """
            SELECT wv.definition_json
            FROM workflows w
            JOIN workflow_versions wv ON wv.workflow_id = w.id AND wv.version_number = w.current_version
            WHERE w.is_enabled = 1;
            """
        )
        let decoder = JSONDecoder()
        for row in rows {
            if let json = row["definition_json"]?.stringValue,
               let wf = try? decoder.decode(WorkflowDefinition.self, from: Data(json.utf8)) {
                workflows[wf.id] = wf
            }
        }
    }

    public func delete(id: String) async throws {
        workflows.removeValue(forKey: id)
        try await database.execute("DELETE FROM workflows WHERE id = ?;", parameters: [.text(id)])
    }

    public func get(id: String) -> WorkflowDefinition? {
        workflows[id]
    }

    public func list() -> [WorkflowDefinition] {
        Array(workflows.values).sorted { $0.name < $1.name }
    }

    public func run(workflowId: String, inputs: [String: String] = [:], mode: OperatingMode = .act) async throws -> WorkflowRunTrace {
        guard let wf = workflows[workflowId] else {
            throw GlideError.resourceNotFound("Workflow '\(workflowId)' not found.")
        }
        let start = GlideClock.monotonicMs()
        var mergedVars = wf.variables
        for (k, v) in inputs { mergedVars[k] = v }

        var results: [ActionResult] = []
        for step in wf.steps {
            if let condVar = step.conditionVariable, let expected = step.conditionEquals {
                if mergedVars[condVar] != expected {
                    continue
                }
            }
            for iteration in 0..<step.maxIterations {
                var iterVars = mergedVars
                iterVars["iteration"] = "\(iteration)"
                let resolvedParams = step.parameterTemplates.mapValues { Self.interpolate($0, with: iterVars) }
                let resolvedResource = step.targetResourceTemplate.map { Self.interpolate($0, with: iterVars) }
                let action = GlideAction(
                    type: step.actionType,
                    targetApp: step.targetApp,
                    targetResource: resolvedResource,
                    parameters: resolvedParams,
                    preferredPathways: [.nativeAPI, .deterministicLocal, .browserDOM],
                    trust: .userDirect
                )
                let res = try await executor.executeAction(action, mode: mode)
                results.append(res)
            }
        }
        return WorkflowRunTrace(
            workflowId: wf.id,
            succeeded: results.allSatisfy(\.succeeded),
            stepResults: results,
            durationMs: GlideClock.monotonicMs() - start
        )
    }

    public static func interpolate(_ template: String, with variables: [String: String]) -> String {
        var result = template
        for (k, v) in variables {
            result = result.replacingOccurrences(of: "{{\(k)}}", with: v)
        }
        return result
    }
}

public enum RecorderState: String, Codable, Sendable {
    case idle
    case recording
    case paused
}

public struct RecordedSemanticEvent: Codable, Sendable, Equatable {
    public let actionType: String
    public let targetApp: String?
    public let targetResource: String?
    public let parameters: [String: String]
    public let isProtectedField: Bool

    public init(actionType: String, targetApp: String? = nil, targetResource: String? = nil, parameters: [String: String] = [:], isProtectedField: Bool = false) {
        self.actionType = actionType
        self.targetApp = targetApp
        self.targetResource = targetResource
        self.parameters = parameters
        self.isProtectedField = isProtectedField
    }
}

/// "Teach Glide" workflow recorder & compiler (Section 16 & 8F).
/// Excludes protected/sensitive inputs, extracts parameterized variables, and compiles semantic demos into reusable workflows.
public actor TeachGlideRecorder {
    private var state: RecorderState = .idle
    private var recordedEvents: [RecordedSemanticEvent] = []
    private let redactor = SensitiveDataRedactor()

    public init() {}

    public func currentState() -> RecorderState { state }

    public func startRecording() {
        recordedEvents.removeAll()
        state = .recording
    }

    public func pauseRecording() {
        if state == .recording { state = .paused }
    }

    public func resumeRecording() {
        if state == .paused { state = .recording }
    }

    public func record(_ event: RecordedSemanticEvent) {
        guard state == .recording else { return }
        // Never record password/protected inputs or sensitive secrets
        if event.isProtectedField { return }
        if event.parameters.values.contains(where: { redactor.containsSensitiveData($0) }) { return }
        recordedEvents.append(event)
    }

    /// Stops recording and compiles recorded semantic events into a parameterized WorkflowDefinition.
    public func stopAndCompile(workflowName: String, description: String = "") -> WorkflowDefinition {
        state = .idle
        var variables: [String: String] = [:]
        var steps: [WorkflowStepDefinition] = []

        for (idx, ev) in recordedEvents.enumerated() {
            var paramTemplates = ev.parameters
            var resourceTemplate = ev.targetResource

            // Parameterize common variable fields automatically
            let parameterizableKeys = ["source", "path", "output_path", "destination", "title", "report_name", "chart_title"]
            for key in parameterizableKeys {
                if let val = paramTemplates[key], !val.isEmpty {
                    let varName = key == "path" && idx == 0 ? "input_file" : key
                    variables[varName] = val
                    paramTemplates[key] = "{{\(varName)}}"
                    if resourceTemplate == val {
                        resourceTemplate = "{{\(varName)}}"
                    }
                }
            }

            steps.append(WorkflowStepDefinition(
                title: "Step \(idx + 1): \(ev.actionType)",
                actionType: ev.actionType,
                targetApp: ev.targetApp,
                targetResourceTemplate: resourceTemplate,
                parameterTemplates: paramTemplates
            ))
        }

        return WorkflowDefinition(
            name: workflowName,
            description: description,
            variables: variables,
            steps: steps,
            validated: false,
            createdFrom: "teach_glide"
        )
    }
}
