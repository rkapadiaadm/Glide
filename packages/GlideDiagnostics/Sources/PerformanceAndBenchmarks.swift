import Foundation
import GlideCore

public struct LatencyStats: Codable, Sendable, Equatable {
    public let count: Int
    public let minMs: Double
    public let maxMs: Double
    public let meanMs: Double
    public let p50Ms: Double
    public let p95Ms: Double
    public let p99Ms: Double

    public static func compute(from samples: [Double]) -> LatencyStats {
        guard !samples.isEmpty else {
            return LatencyStats(count: 0, minMs: 0, maxMs: 0, meanMs: 0, p50Ms: 0, p95Ms: 0, p99Ms: 0)
        }
        let sorted = samples.sorted()
        let count = sorted.count
        let sum = sorted.reduce(0, +)
        func percentile(_ p: Double) -> Double {
            if count == 1 { return sorted[0] }
            let rank = p * Double(count - 1)
            let lower = Int(floor(rank))
            let upper = Int(ceil(rank))
            if lower == upper { return sorted[lower] }
            let frac = rank - Double(lower)
            return sorted[lower] + frac * (sorted[upper] - sorted[lower])
        }
        return LatencyStats(
            count: count,
            minMs: sorted.first ?? 0,
            maxMs: sorted.last ?? 0,
            meanMs: sum / Double(count),
            p50Ms: percentile(0.50),
            p95Ms: percentile(0.95),
            p99Ms: percentile(0.99)
        )
    }
}

public struct MetricSample: Codable, Sendable {
    public let name: String
    public let category: String
    public let valueMs: Double
    public let isWarm: Bool
    public let timestamp: String

    public init(name: String, category: String, valueMs: Double, isWarm: Bool = true, timestamp: String = GlideClock.nowISO8601()) {
        self.name = name
        self.category = category
        self.valueMs = valueMs
        self.isWarm = isWarm
        self.timestamp = timestamp
    }
}

/// Real-time performance monitor tracking warm and cold latency distributions (p50, p95, p99).
public actor PerformanceMonitor {
    private var samples: [String: [MetricSample]] = [:]
    private let maxSamplesPerMetric: Int

    public init(maxSamplesPerMetric: Int = 5000) {
        self.maxSamplesPerMetric = maxSamplesPerMetric
    }

    public func record(name: String, category: String, valueMs: Double, isWarm: Bool = true) {
        var bucket = samples[name] ?? []
        bucket.append(MetricSample(name: name, category: category, valueMs: valueMs, isWarm: isWarm))
        if bucket.count > maxSamplesPerMetric {
            bucket.removeFirst(bucket.count - maxSamplesPerMetric)
        }
        samples[name] = bucket
    }

    public func stats(for name: String, warmOnly: Bool? = nil) -> LatencyStats {
        let raw = samples[name] ?? []
        let filtered: [Double]
        if let warmOnly {
            filtered = raw.filter { $0.isWarm == warmOnly }.map(\.valueMs)
        } else {
            filtered = raw.map(\.valueMs)
        }
        return LatencyStats.compute(from: filtered)
    }

    public func allMetricNames() -> [String] {
        Array(samples.keys).sorted()
    }

    public func summaryReport() -> [String: LatencyStats] {
        var out: [String: LatencyStats] = [:]
        for key in samples.keys {
            out[key] = stats(for: key)
        }
        return out
    }
}

public struct BenchmarkScenarioDefinition: Codable, Sendable, Equatable {
    public let id: Int
    public let slug: String
    public let title: String
    public let category: String
    public let targetPathway: ExecutionPathway
    public let baselineDescription: String
    public let executableOnCurrentHost: Bool

    public init(
        id: Int,
        slug: String,
        title: String,
        category: String,
        targetPathway: ExecutionPathway,
        baselineDescription: String,
        executableOnCurrentHost: Bool
    ) {
        self.id = id
        self.slug = slug
        self.title = title
        self.category = category
        self.targetPathway = targetPathway
        self.baselineDescription = baselineDescription
        self.executableOnCurrentHost = executableOnCurrentHost
    }
}

public struct BenchmarkScenarioResult: Codable, Sendable {
    public let scenario: BenchmarkScenarioDefinition
    public let status: String // "passed", "failed", "awaiting_macos_hardware"
    public let runs: Int
    public let successes: Int
    public let failures: Int
    public let coldCompletionMs: Double?
    public let warmCompletion: LatencyStats?
    public let timeToFirstActionMs: Double?
    public let baselineCompletionMs: Double?
    public let speedupRatio: Double?
    public let aiCallsPerRun: Int
    public let visualInteractionsPerRun: Int
    public let verificationPassed: Bool
    public let notes: String

    public init(
        scenario: BenchmarkScenarioDefinition,
        status: String,
        runs: Int,
        successes: Int,
        failures: Int,
        coldCompletionMs: Double?,
        warmCompletion: LatencyStats?,
        timeToFirstActionMs: Double?,
        baselineCompletionMs: Double?,
        speedupRatio: Double?,
        aiCallsPerRun: Int,
        visualInteractionsPerRun: Int,
        verificationPassed: Bool,
        notes: String
    ) {
        self.scenario = scenario
        self.status = status
        self.runs = runs
        self.successes = successes
        self.failures = failures
        self.coldCompletionMs = coldCompletionMs
        self.warmCompletion = warmCompletion
        self.timeToFirstActionMs = timeToFirstActionMs
        self.baselineCompletionMs = baselineCompletionMs
        self.speedupRatio = speedupRatio
        self.aiCallsPerRun = aiCallsPerRun
        self.visualInteractionsPerRun = visualInteractionsPerRun
        self.verificationPassed = verificationPassed
        self.notes = notes
    }
}

public struct BenchmarkReport: Codable, Sendable {
    public let generatedAt: String
    public let hardware: HardwareProfile
    public let results: [BenchmarkScenarioResult]

    public init(generatedAt: String = GlideClock.nowISO8601(), hardware: HardwareProfile, results: [BenchmarkScenarioResult]) {
        self.generatedAt = generatedAt
        self.hardware = hardware
        self.results = results
    }

    public func toMarkdown() -> String {
        var lines: [String] = [
            "# Project Glide — Reproducible Benchmark Report",
            "",
            "- **Generated At:** \(generatedAt)",
            "- **Host OS:** \(hardware.osName) (\(hardware.osVersion))",
            "- **Architecture:** \(hardware.architecture) — \(hardware.cpuBrand)",
            "- **Logical CPUs:** \(hardware.logicalCPUs) | **RAM:** \(String(format: "%.1f", hardware.totalRAMGB)) GB (`\(hardware.memoryTier.rawValue)`)",
            "- **GPU:** \(hardware.gpuDescription)",
            "",
            "> [!NOTE]",
            "> All timings below are real wall-clock measurements taken on the host above. Scenarios requiring macOS-exclusive UI/AppKit/AXUIElement/Metal hardware are explicitly marked `awaiting_macos_hardware` and never fabricated.",
            "",
            "| # | Scenario | Status | Cold (ms) | Warm p50 (ms) | Warm p95 (ms) | Warm p99 (ms) | Baseline (ms) | Speedup | AI Calls | Verified |",
            "|---|---|---|---|---|---|---|---|---|---|---|",
        ]

        for r in results.sorted(by: { $0.scenario.id < $1.scenario.id }) {
            let cold = r.coldCompletionMs.map { String(format: "%.3f", $0) } ?? "—"
            let p50 = r.warmCompletion.map { String(format: "%.3f", $0.p50Ms) } ?? "—"
            let p95 = r.warmCompletion.map { String(format: "%.3f", $0.p95Ms) } ?? "—"
            let p99 = r.warmCompletion.map { String(format: "%.3f", $0.p99Ms) } ?? "—"
            let base = r.baselineCompletionMs.map { String(format: "%.2f", $0) } ?? "—"
            let sp = r.speedupRatio.map { String(format: "%.1fx", $0) } ?? "—"
            let ver = r.verificationPassed ? "Yes" : (r.status == "awaiting_macos_hardware" ? "Pending Mac" : "No")
            lines.append("| \(r.scenario.id) | \(r.scenario.title) | `\(r.status)` | \(cold) | \(p50) | \(p95) | \(p99) | \(base) | \(sp) | \(r.aiCallsPerRun) | \(ver) |")
        }

        let passed = results.filter { $0.status == "passed" }.count
        let failed = results.filter { $0.status == "failed" }.count
        let pending = results.filter { $0.status == "awaiting_macos_hardware" }.count
        let tenX = results.filter { ($0.speedupRatio ?? 0) >= 10.0 }.count

        lines.append("")
        lines.append("## Summary")
        lines.append("- **Executed & Passed:** \(passed) / \(results.count)")
        lines.append("- **Failed:** \(failed)")
        lines.append("- **Awaiting Apple Silicon macOS Hardware:** \(pending)")
        lines.append("- **Workloads Demonstrating >=10x Speedup vs Measured Reference Baseline:** \(tenX)")
        return lines.joined(separator: "\n") + "\n"
    }
}

/// Complete catalog of the 30 representative benchmark scenarios defined in Section 24.
public enum GlideBenchmarkCatalog {
    public static func allScenarios(isMacOS: Bool) -> [BenchmarkScenarioDefinition] {
        [
            BenchmarkScenarioDefinition(id: 1, slug: "open_safari", title: "Open Safari", category: "app_control", targetPathway: .nativeAPI, baselineDescription: "macOS GUI launch & wait", executableOnCurrentHost: isMacOS),
            BenchmarkScenarioDefinition(id: 2, slug: "open_website", title: "Open a website", category: "browser", targetPathway: .browserDOM, baselineDescription: "Visual navigation", executableOnCurrentHost: true),
            BenchmarkScenarioDefinition(id: 3, slug: "create_folder", title: "Create a folder", category: "filesystem", targetPathway: .nativeAPI, baselineDescription: "Iterative visual/shell baseline", executableOnCurrentHost: true),
            BenchmarkScenarioDefinition(id: 4, slug: "rename_file", title: "Rename a file", category: "filesystem", targetPathway: .nativeAPI, baselineDescription: "GUI Finder rename baseline", executableOnCurrentHost: true),
            BenchmarkScenarioDefinition(id: 5, slug: "organize_100_files", title: "Organize 100 test files", category: "filesystem", targetPathway: .nativeAPI, baselineDescription: "Per-file simulated visual/screenshot loop", executableOnCurrentHost: true),
            BenchmarkScenarioDefinition(id: 6, slug: "search_document", title: "Search for a document", category: "filesystem", targetPathway: .nativeAPI, baselineDescription: "Recursive scan + FTS5", executableOnCurrentHost: true),
            BenchmarkScenarioDefinition(id: 7, slug: "create_text_document", title: "Create a text document", category: "documents", targetPathway: .nativeAPI, baselineDescription: "GUI editor launch & typing", executableOnCurrentHost: true),
            BenchmarkScenarioDefinition(id: 8, slug: "populate_spreadsheet", title: "Populate a spreadsheet", category: "spreadsheets", targetPathway: .nativeAPI, baselineDescription: "Cell-by-cell UI entry", executableOnCurrentHost: true),
            BenchmarkScenarioDefinition(id: 9, slug: "generate_chart", title: "Generate a chart", category: "spreadsheets", targetPathway: .nativeAPI, baselineDescription: "GUI chart wizard", executableOnCurrentHost: true),
            BenchmarkScenarioDefinition(id: 10, slug: "export_pdf", title: "Export a PDF", category: "documents", targetPathway: .nativeAPI, baselineDescription: "Print dialog export", executableOnCurrentHost: true),
            BenchmarkScenarioDefinition(id: 11, slug: "create_reminder", title: "Create a reminder", category: "productivity", targetPathway: .nativeAPI, baselineDescription: "Reminders UI creation", executableOnCurrentHost: true),
            BenchmarkScenarioDefinition(id: 12, slug: "prepare_calendar_event", title: "Prepare a calendar event", category: "productivity", targetPathway: .nativeAPI, baselineDescription: "Calendar UI creation", executableOnCurrentHost: true),
            BenchmarkScenarioDefinition(id: 13, slug: "draft_email", title: "Draft an email", category: "productivity", targetPathway: .deterministicLocal, baselineDescription: "Mail composer UI", executableOnCurrentHost: true),
            BenchmarkScenarioDefinition(id: 14, slug: "extract_pdf_info", title: "Extract information from a PDF", category: "documents", targetPathway: .nativeAPI, baselineDescription: "Screenshot OCR extraction", executableOnCurrentHost: true),
            BenchmarkScenarioDefinition(id: 15, slug: "summarize_multiple_docs", title: "Summarize multiple documents", category: "parallel_io", targetPathway: .nativeAPI, baselineDescription: "Sequential read & summarize", executableOnCurrentHost: true),
            BenchmarkScenarioDefinition(id: 16, slug: "complete_local_form", title: "Complete a local test form", category: "browser", targetPathway: .browserDOM, baselineDescription: "Screenshot coordinate clicking", executableOnCurrentHost: true),
            BenchmarkScenarioDefinition(id: 17, slug: "switch_applications", title: "Switch applications", category: "app_control", targetPathway: .nativeAPI, baselineDescription: "macOS NSWorkspace activation", executableOnCurrentHost: isMacOS),
            BenchmarkScenarioDefinition(id: 18, slug: "process_csv", title: "Process a CSV", category: "spreadsheets", targetPathway: .nativeAPI, baselineDescription: "Manual spreadsheet aggregation", executableOnCurrentHost: true),
            BenchmarkScenarioDefinition(id: 19, slug: "compare_two_documents", title: "Compare two documents", category: "documents", targetPathway: .deterministicLocal, baselineDescription: "Manual line-by-line diff", executableOnCurrentHost: true),
            BenchmarkScenarioDefinition(id: 20, slug: "create_project_structure", title: "Create a project folder structure", category: "filesystem", targetPathway: .nativeAPI, baselineDescription: "Per-directory UI creation", executableOnCurrentHost: true),
            BenchmarkScenarioDefinition(id: 21, slug: "execute_saved_workflow", title: "Execute a saved workflow", category: "workflows", targetPathway: .deterministicLocal, baselineDescription: "Re-planning via LLM each run", executableOnCurrentHost: true),
            BenchmarkScenarioDefinition(id: 22, slug: "locate_ui_control", title: "Locate a UI control", category: "accessibility", targetPathway: .semanticAccessibility, baselineDescription: "Full-screen VLM coordinate lookup", executableOnCurrentHost: true),
            BenchmarkScenarioDefinition(id: 23, slug: "respond_interrupted_command", title: "Respond to an interrupted command", category: "voice", targetPathway: .deterministicLocal, baselineDescription: "Wait for old plan timeout", executableOnCurrentHost: true),
            BenchmarkScenarioDefinition(id: 24, slug: "recover_unexpected_dialog", title: "Recover from an unexpected dialog", category: "recovery", targetPathway: .semanticAccessibility, baselineDescription: "Retry loop failure", executableOnCurrentHost: true),
            BenchmarkScenarioDefinition(id: 25, slug: "handle_missing_file", title: "Handle a missing file", category: "recovery", targetPathway: .nativeAPI, baselineDescription: "Uncaught crash / timeout", executableOnCurrentHost: true),
            BenchmarkScenarioDefinition(id: 26, slug: "undo_reversible_operation", title: "Undo a reversible operation", category: "journal", targetPathway: .deterministicLocal, baselineDescription: "Manual file restoration", executableOnCurrentHost: true),
            BenchmarkScenarioDefinition(id: 27, slug: "cancel_running_task", title: "Cancel a running task", category: "safety", targetPathway: .deterministicLocal, baselineDescription: "Target <100ms emergency stop", executableOnCurrentHost: true),
            BenchmarkScenarioDefinition(id: 28, slug: "process_batch_images", title: "Process a batch of images", category: "perception", targetPathway: .deterministicLocal, baselineDescription: "Full-frame uncached processing", executableOnCurrentHost: true),
            BenchmarkScenarioDefinition(id: 29, slug: "produce_weekly_report", title: "Produce a weekly report from test data", category: "workflows", targetPathway: .nativeAPI, baselineDescription: "Manual multi-step compilation", executableOnCurrentHost: true),
            BenchmarkScenarioDefinition(id: 30, slug: "multi_app_workflow", title: "Complete a multi-application workflow", category: "workflows", targetPathway: .nativeAPI, baselineDescription: "Manual cross-app execution", executableOnCurrentHost: true),
        ]
    }
}
