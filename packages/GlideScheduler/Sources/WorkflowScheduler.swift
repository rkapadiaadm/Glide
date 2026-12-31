import Foundation
import GlideCore
import GlideWorkflows
import GlideMemory

public enum ScheduleTriggerType: String, Codable, CaseIterable, Sendable {
    case oneTime = "one_time"
    case daily = "daily"
    case weekly = "weekly"
    case monthly = "monthly"
    case interval = "interval"
    case fileCreated = "file_created"
    case folderChanged = "folder_changed"
    case appLaunch = "app_launch"
    case condition = "condition"
    case webhook = "webhook"
}

public enum MissedRunPolicy: String, Codable, Sendable {
    case skip = "skip"
    case runOnWake = "run_on_wake"
    case retryOnce = "retry_once"
}

public struct ScheduledJob: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let workflowId: String
    public let name: String
    public let triggerType: ScheduleTriggerType
    public let triggerConfig: [String: String]
    public let requiresForeground: Bool
    public let missedRunPolicy: MissedRunPolicy
    public let maxRetries: Int
    public var isEnabled: Bool
    public var nextRunAt: Date?
    public var lastRunAt: Date?

    public init(
        id: String = UUID().uuidString,
        workflowId: String,
        name: String,
        triggerType: ScheduleTriggerType,
        triggerConfig: [String: String] = [:],
        requiresForeground: Bool = false,
        missedRunPolicy: MissedRunPolicy = .runOnWake,
        maxRetries: Int = 2,
        isEnabled: Bool = true,
        nextRunAt: Date? = nil,
        lastRunAt: Date? = nil
    ) {
        self.id = id
        self.workflowId = workflowId
        self.name = name
        self.triggerType = triggerType
        self.triggerConfig = triggerConfig
        self.requiresForeground = requiresForeground
        self.missedRunPolicy = missedRunPolicy
        self.maxRetries = maxRetries
        self.isEnabled = isEnabled
        self.nextRunAt = nextRunAt
        self.lastRunAt = lastRunAt
    }
}

public struct JobRunRecord: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let jobId: String
    public let status: String // "completed", "failed", "missed", "waiting_foreground", "cancelled"
    public let durationMs: Double
    public let errorMessage: String?
    public let createdAt: String
}

/// Local background workflow scheduler supporting time, interval, file/folder creation,
/// missed-run sleep/lock recovery policies, and non-intrusive foreground deferral (Section 14).
public actor WorkflowScheduler {
    private let workflowEngine: WorkflowEngine
    private let database: SQLiteDatabase
    private var jobs: [String: ScheduledJob] = [:]
    private var runs: [JobRunRecord] = []
    private var knownFolderFiles: [String: Set<String>] = [:]
    private var isDeviceLockedOrAsleep: Bool = false

    public init(workflowEngine: WorkflowEngine, database: SQLiteDatabase) {
        self.workflowEngine = workflowEngine
        self.database = database
    }

    public func setDeviceLockedOrAsleep(_ locked: Bool) {
        self.isDeviceLockedOrAsleep = locked
    }

    public func registerJob(_ job: ScheduledJob) async throws {
        jobs[job.id] = job
        let now = GlideClock.nowISO8601()
        let configJSON = (try? String(data: JSONEncoder().encode(job.triggerConfig), encoding: .utf8)) ?? "{}"
        let fmt = ISO8601DateFormatter()
        try await database.execute(
            """
            INSERT INTO scheduled_jobs (id, workflow_id, name, trigger_type, trigger_config_json, requires_foreground, missed_run_policy, max_retries, is_enabled, next_run_at, created_at, updated_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET name=excluded.name, is_enabled=excluded.is_enabled, next_run_at=excluded.next_run_at, updated_at=excluded.updated_at;
            """,
            parameters: [
                .text(job.id), .text(job.workflowId), .text(job.name), .text(job.triggerType.rawValue),
                .text(configJSON), .integer(job.requiresForeground ? 1 : 0),
                .text(job.missedRunPolicy.rawValue), .integer(Int64(job.maxRetries)),
                .integer(job.isEnabled ? 1 : 0),
                job.nextRunAt.map { .text(fmt.string(from: $0)) } ?? .null,
                .text(now), .text(now),
            ]
        )

        // Snapshot initial directory contents for file_created / folder_changed triggers
        if (job.triggerType == .fileCreated || job.triggerType == .folderChanged),
           let watchDir = job.triggerConfig["watch_folder"] {
            let existing = (try? FileManager.default.contentsOfDirectory(atPath: watchDir)) ?? []
            knownFolderFiles[job.id] = Set(existing)
        }
    }

    public func pauseJob(id: String) {
        jobs[id]?.isEnabled = false
    }

    public func resumeJob(id: String) {
        jobs[id]?.isEnabled = true
    }

    public func listJobs() -> [ScheduledJob] {
        Array(jobs.values).sorted { $0.name < $1.name }
    }

    public func listRuns() -> [JobRunRecord] {
        runs
    }

    /// Evaluates due time triggers and watched folder triggers once (called on scheduler tick or wake).
    public func tick(now: Date = Date(), userActiveForegroundBusy: Bool = false) async throws -> [JobRunRecord] {
        var tickRuns: [JobRunRecord] = []

        for (id, job) in jobs where job.isEnabled {
            var shouldRun = false
            var dynamicInputs: [String: String] = [:]

            switch job.triggerType {
            case .oneTime, .daily, .weekly, .monthly, .interval:
                if let next = job.nextRunAt, next <= now {
                    shouldRun = true
                }
            case .fileCreated, .folderChanged:
                if let watchDir = job.triggerConfig["watch_folder"],
                   let current = try? Set(FileManager.default.contentsOfDirectory(atPath: watchDir)) {
                    let previous = knownFolderFiles[id] ?? []
                    let added = current.subtracting(previous)
                    if !added.isEmpty {
                        let extFilter = job.triggerConfig["extension"]?.lowercased()
                        let matched = added.filter { extFilter == nil || $0.lowercased().hasSuffix(".\(extFilter!)") }
                        knownFolderFiles[id] = current
                        if let firstNew = matched.sorted().first {
                            shouldRun = true
                            dynamicInputs["trigger_file"] = (watchDir as NSString).appendingPathComponent(firstNew)
                        }
                    }
                }
            default:
                break
            }

            guard shouldRun else { continue }

            // Never attempt to bypass OS locking mechanisms; record missed run and apply policy on wake
            if isDeviceLockedOrAsleep {
                let rec = try await recordRun(jobId: id, status: "missed", durationMs: 0, error: "Device locked or asleep; deferred under policy \(job.missedRunPolicy.rawValue).")
                tickRuns.append(rec)
                if job.missedRunPolicy == .skip {
                    jobs[id]?.nextRunAt = computeNextRun(for: job, from: now)
                }
                continue
            }

            // Do not hijack active mouse/keyboard when foreground control is required
            if job.requiresForeground && userActiveForegroundBusy {
                let rec = try await recordRun(jobId: id, status: "waiting_foreground", durationMs: 0, error: "Deferred until user grants foreground control.")
                tickRuns.append(rec)
                continue
            }

            let start = GlideClock.monotonicMs()
            do {
                _ = try await workflowEngine.run(workflowId: job.workflowId, inputs: dynamicInputs, mode: .autopilot)
                let rec = try await recordRun(jobId: id, status: "completed", durationMs: GlideClock.monotonicMs() - start, error: nil)
                tickRuns.append(rec)
            } catch {
                let rec = try await recordRun(jobId: id, status: "failed", durationMs: GlideClock.monotonicMs() - start, error: error.localizedDescription)
                tickRuns.append(rec)
            }

            jobs[id]?.lastRunAt = now
            jobs[id]?.nextRunAt = computeNextRun(for: job, from: now)
            if job.triggerType == .oneTime {
                jobs[id]?.isEnabled = false
            }
        }
        return tickRuns
    }

    private func computeNextRun(for job: ScheduledJob, from date: Date) -> Date? {
        switch job.triggerType {
        case .oneTime: return nil
        case .interval:
            let sec = Double(job.triggerConfig["interval_seconds"] ?? "3600") ?? 3600
            return date.addingTimeInterval(max(60, sec))
        case .daily: return date.addingTimeInterval(86_400)
        case .weekly: return date.addingTimeInterval(86_400 * 7)
        case .monthly: return date.addingTimeInterval(86_400 * 30)
        default: return nil
        }
    }

    private func recordRun(jobId: String, status: String, durationMs: Double, error: String?) async throws -> JobRunRecord {
        let now = GlideClock.nowISO8601()
        let rec = JobRunRecord(id: UUID().uuidString, jobId: jobId, status: status, durationMs: durationMs, errorMessage: error, createdAt: now)
        runs.append(rec)
        try await database.execute(
            "INSERT INTO job_runs (id, scheduled_job_id, status, duration_ms, error_message, created_at) VALUES (?, ?, ?, ?, ?, ?);",
            parameters: [.text(rec.id), .text(jobId), .text(status), .double(durationMs), error.map(SQLiteValue.text) ?? .null, .text(now)]
        )
        return rec
    }
}
