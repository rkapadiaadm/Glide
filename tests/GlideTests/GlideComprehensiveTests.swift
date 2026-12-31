import XCTest
import Foundation
import GlideCore
import GlideDiagnostics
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
import GlideUI

final class GlideComprehensiveTests: XCTestCase {
    private var tempRoot: String!

    override func setUpWithError() throws {
        tempRoot = NSTemporaryDirectory() + "/glide_tests_\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot {
            try? FileManager.default.removeItem(atPath: tempRoot)
        }
    }

    private func repoRootPath() -> String {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // GlideTests
            .deletingLastPathComponent() // tests
            .deletingLastPathComponent() // Glide
            .path
    }

    // MARK: - 1. Core, Hardware, Deterministic Intent Fast-Path & Math

    func testHardwareDetectorAndMemoryClassification() {
        let profile = HardwareDetector().detect()
        XCTAssertGreaterThan(profile.logicalCPUs, 0)
        XCTAssertGreaterThan(profile.totalRAMBytes, 0)
        XCTAssertEqual(MemoryTier.classify(totalRAMBytes: 16 * 1_073_741_824), .tier16GB)
        XCTAssertEqual(MemoryTier.classify(totalRAMBytes: 24 * 1_073_741_824), .tier24GB)
        XCTAssertEqual(MemoryTier.classify(totalRAMBytes: 32 * 1_073_741_824), .tier32GBPlus)
        XCTAssertEqual(MemoryTier.classify(totalRAMBytes: 64 * 1_073_741_824), .tier32GBPlus)
    }

    func testDeterministicIntentEngineSub20msLatencyAndCoverage() {
        let engine = DeterministicIntentEngine()
        let inputs = [
            "Open Safari",
            "Next tab",
            "Scroll down",
            "Open Settings",
            "Create folder /tmp/demo",
            "Go back",
            "Stop",
            "Pause",
            "Resume",
            "Undo the last change",
            "Switch to turbo mode",
            "Calculate (125 * 4) + 50 / 2",
            "Open github.com",
            "Remember that my default currency is CAD",
            "Remind me to send weekly report",
        ]
        var latencies: [Double] = []
        for cmd in inputs {
            let match = engine.recognize(cmd)
            XCTAssertNotNil(match, "Expected deterministic hit for: \(cmd)")
            if let m = match { latencies.append(m.latencyMs) }
        }
        let stats = LatencyStats.compute(from: latencies)
        XCTAssertLessThan(stats.p95Ms, 20.0, "Tier 0 intent p95 exceeded 20ms target: \(stats.p95Ms)ms")

        let calc = engine.recognize("Calculate (125 * 4) + 50 / 2")
        if case let .calculate(_, result) = calc?.intent {
            XCTAssertEqual(result, 525.0, accuracy: 0.0001)
        } else {
            XCTFail("Expected calculate intent")
        }
    }

    func testUpdateManagerRejectsInsecureAndUnsignedManifests() async {
        let mgr = UpdateManager(currentVersion: SemanticVersion(major: 0, minor: 1, patch: 0, prerelease: "alpha"))
        let insecure = UpdateManifest(version: "0.2.0", channel: "stable", downloadURL: "http://example.com/glide.dmg", sha256: String(repeating: "a", count: 64), signatureBase64: "sig", releaseNotes: "", minimumMacOSVersion: "15.0")
        let res1 = await mgr.evaluate(manifest: insecure)
        XCTAssertFalse(res1.updateAvailable)

        let valid = UpdateManifest(version: "0.2.0", channel: "stable", downloadURL: "https://releases.glide.dev/glide-0.2.0.dmg", sha256: String(repeating: "a", count: 64), signatureBase64: "validSig==", releaseNotes: "Perf", minimumMacOSVersion: "15.0")
        let res2 = await mgr.evaluate(manifest: valid)
        XCTAssertTrue(res2.updateAvailable)
    }

    // MARK: - 2. Security, Privacy, Redaction & Emergency Stop

    func testSecurityPolicyBlocksShellPromptInjectionAndUnauthorizedAccess() async throws {
        let perm = PermissionManager()
        let estop = EmergencyStopController()
        let policy = SecurityPolicyEngine(permissionManager: perm, emergencyStop: estop)

        // 1. Raw shell execution always blocked
        do {
            _ = try await policy.evaluate(GlideAction(type: "shell.raw", parameters: ["cmd": "rm -rf /"]), mode: .act)
            XCTFail("Must block raw shell")
        } catch GlideError.policyViolation {}

        // 2. Untrusted content prompt injection blocked for medium/high risk
        await perm.authorizeFolder(tempRoot)
        do {
            _ = try await policy.evaluate(GlideAction(type: "file.move", targetResource: "\(tempRoot!)/a.txt", parameters: ["source": "\(tempRoot!)/a.txt", "destination": "\(tempRoot!)/b.txt"], trust: .untrustedExternal), mode: .act)
            XCTFail("Must block untrusted external mutation")
        } catch GlideError.untrustedContentBlocked {}

        // 3. Unauthorized folder blocked
        do {
            _ = try await policy.evaluate(GlideAction(type: "file.rename", targetResource: "/etc/hosts", parameters: ["source": "/etc/hosts", "new_name": "x"]), mode: .act)
            XCTFail("Must deny unauthorized folder")
        } catch GlideError.permissionDenied {}

        // 4. ASK mode blocks mutations
        do {
            _ = try await policy.evaluate(GlideAction(type: "file.create_folder", targetResource: "\(tempRoot!)/f1"), mode: .ask)
            XCTFail("ASK mode must not allow mutations")
        } catch GlideError.permissionDenied {}

        // 5. High-risk action requires explicit approval
        let delAction = GlideAction(type: "file.delete", targetResource: "\(tempRoot!)/x.txt")
        let evalBefore = try await policy.evaluate(delAction, mode: .act)
        XCTAssertFalse(evalBefore.allowed)
        XCTAssertTrue(evalBefore.requiresConfirmation)
        XCTAssertEqual(evalBefore.riskLevel, .high)

        await policy.approveAction(id: delAction.id)
        let evalAfter = try await policy.evaluate(delAction, mode: .act)
        XCTAssertTrue(evalAfter.allowed)

        // 6. Emergency stop halts immediately (<100ms)
        let stopMs = estop.trigger(reason: "Test emergency stop")
        XCTAssertLessThan(stopMs, 100.0)
        do {
            _ = try await policy.evaluate(GlideAction(type: "local.calculate"), mode: .act)
            XCTFail("Must fail when emergency stopped")
        } catch GlideError.emergencyStopped {}
    }

    func testSensitiveDataRedactor() {
        let redactor = SensitiveDataRedactor()
        let raw = "Bearer eyJhbGciOiJIUzI1NiJ9.abcdef1234567890 password=SuperSecret123! sk-1234567890abcdefghijklmno verification code is 482910"
        let cleaned = redactor.redact(raw)
        XCTAssertFalse(cleaned.contains("SuperSecret123!"))
        XCTAssertFalse(cleaned.contains("sk-1234567890abcdefghijklmno"))
        XCTAssertFalse(cleaned.contains("482910"))
        XCTAssertTrue(redactor.containsSensitiveData(raw))
    }

    // MARK: - 3. SQLite 25-Table Schema, Migrations, Integrity & Backup

    func testAll25DatabaseTablesMigrateAndPassIntegrityAndBackup() async throws {
        let dbPath = "\(tempRoot!)/glide.sqlite"
        let db = try SQLiteDatabase(path: dbPath)
        try await GlideDatabaseMigrations.bootstrap(database: db, repoRoot: repoRootPath())

        let ok = try await db.integrityCheck()
        XCTAssertTrue(ok)

        let rows = try await db.query("SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%';")
        let tableNames = Set(rows.compactMap { $0["name"]?.stringValue })

        let required25 = [
            "users", "preferences", "conversations", "messages", "tasks",
            "task_steps", "task_dependencies", "task_checkpoints", "action_history",
            "operation_journal", "workflows", "workflow_versions", "scheduled_jobs",
            "job_runs", "memories", "memory_sources", "embeddings", "projects",
            "application_connectors", "permissions", "model_configurations",
            "performance_metrics", "plugins", "audit_events", "application_settings",
        ]
        for table in required25 {
            XCTAssertTrue(tableNames.contains(table), "Missing required table: \(table)")
        }

        // Verify online backup
        let backupPath = "\(tempRoot!)/backup.sqlite"
        try await db.backup(to: backupPath)
        let backupDB = try SQLiteDatabase(path: backupPath)
        let backupOK = try await backupDB.integrityCheck()
        XCTAssertTrue(backupOK)
    }

    // MARK: - 4. Persistent Memory (FTS5 + Embeddings + Isolation + Privacy)

    func testMemoryEngineHybridSearchIsolationPrivacyAndExportImport() async throws {
        let db = try SQLiteDatabase(path: "\(tempRoot!)/mem.sqlite")
        try await GlideDatabaseMigrations.bootstrap(database: db)
        let memory = MemoryEngine(database: db)

        // Store global preference
        let pref = try await memory.remember(
            category: .preference,
            key: "spreadsheet_currency",
            content: "Whenever I ask for a spreadsheet, use CAD as the default currency.",
            tags: ["spreadsheet", "currency", "cad"]
        )
        XCTAssertEqual(pref.version, 1)

        // Deduplication check
        let dup = try await memory.remember(
            category: .preference,
            key: "spreadsheet_currency",
            content: "Whenever I ask for a spreadsheet, use CAD as the default currency."
        )
        XCTAssertEqual(dup.id, pref.id)

        // Project-specific memory isolation
        let projA = try await memory.createProject(name: "Flying Taxi")
        let projB = try await memory.createProject(name: "Web Store")
        _ = try await memory.remember(
            category: .projectMemory,
            key: "cad_tool",
            content: "My flying taxi project uses Autodesk Fusion for propulsion brackets.",
            projectId: projA
        )

        let hitsA = try await memory.search(query: "Autodesk Fusion flying taxi", projectId: projA)
        XCTAssertTrue(hitsA.contains { $0.record.content.contains("Autodesk Fusion") })

        let hitsB = try await memory.search(query: "Autodesk Fusion flying taxi", projectId: projB)
        XCTAssertFalse(hitsB.contains { $0.record.projectId == projA }, "Project A memory leaked into Project B")

        // Sensitive data rejection
        do {
            _ = try await memory.remember(category: .personalKnowledge, key: "secret", content: "My api_key=sk-1234567890abcdefghijklmnop")
            XCTFail("Must refuse storing API keys in memory")
        } catch GlideError.policyViolation {}

        // Private session blocks persistence
        do {
            _ = try await memory.remember(category: .shortTerm, key: "tmp", content: "Private note", operatingMode: .privateSession)
            XCTFail("Private mode must block persistent memory")
        } catch GlideError.policyViolation {}

        // Export & re-import
        let exported = try await memory.exportJSON()
        XCTAssertGreaterThan(exported.count, 50)
        try await memory.clearProject(projectId: projA)
        let afterClear = try await memory.listMemories(projectId: projA)
        XCTAssertTrue(afterClear.isEmpty)
        let importedCount = try await memory.importJSON(exported)
        XCTAssertGreaterThanOrEqual(importedCount, 2)
    }

    // MARK: - 5. Intelligent AI Model Router

    func testModelRouterHardwareProfilesLocalOnlyAndThermalShedding() async throws {
        func makeHW(ramGB: UInt64, thermal: ThermalLevel = .nominal) -> HardwareProfile {
            HardwareProfile(
                osName: "macOS", osVersion: "15.4", architecture: "arm64", isAppleSilicon: true,
                cpuBrand: "Apple M4", logicalCPUs: 10, totalRAMBytes: ramGB * 1_073_741_824,
                availableRAMBytes: (ramGB / 2) * 1_073_741_824, memoryTier: MemoryTier.classify(totalRAMBytes: ramGB * 1_073_741_824),
                availableStorageBytes: 200 * 1_073_741_824, gpuDescription: "Apple M4 GPU", supportsMetal: true,
                battery: BatteryStatus(hasBattery: true, isCharging: false, percentage: 80), thermalState: thermal,
                installedTools: [:], supportedInferenceFrameworks: ["MLX"], detectedLocalModels: []
            )
        }

        let router16 = ModelRouter(hardware: makeHW(ramGB: 16), routingMode: .localOnly)
        let rec16 = await router16.recommendModels()
        XCTAssertEqual(rec16.tier2ModelId, "qwen-3.5-9b-instruct-4bit-mlx")
        XCTAssertEqual(rec16.maxConcurrentLoadedModels, 1)

        let router32 = ModelRouter(hardware: makeHW(ramGB: 32), routingMode: .localPreferred)
        let rec32 = await router32.recommendModels()
        XCTAssertEqual(rec32.tier2ModelId, "qwen-3.8-27b-instruct-4bit-mlx")

        // Local-Only blocks Tier 4 cloud
        do {
            _ = try await router16.route(InferenceRequest(messages: [InferenceMessage(role: "user", content: "hi")], requiredTier: .tier4CloudAdvanced))
            XCTFail("Local-Only mode must reject cloud Tier 4")
        } catch GlideError.localOnlyViolation {}

        // Thermal shedding evicts heavy Tier 2 model
        await router16.setModelLoaded("qwen-3.5-9b-instruct-4bit-mlx", loaded: true)
        await router16.setModelLoaded("gemma-4-e2b-it-4bit-mlx", loaded: true)
        let evicted = await router16.handleMemoryOrThermalPressure(thermal: .serious)
        XCTAssertEqual(evicted, ["qwen-3.5-9b-instruct-4bit-mlx"])
    }

    // MARK: - 6. Real-Time Voice VAD, Wake Word & Interruption

    func testVoiceVADWakeWordAndNaturalInterruption() async {
        let vad = VoiceActivityDetector()
        let silence = [Float](repeating: 0.001, count: 320)
        let dSilence = await vad.processFrame(silence)
        XCTAssertFalse(dSilence.isSpeech)
        XCTAssertLessThan(dSilence.processingMs, 50.0)

        // Generate 440Hz sine wave speech-band signal at 16kHz
        var voiceFrame = [Float](repeating: 0, count: 320)
        for i in 0..<320 {
            voiceFrame[i] = 0.25 * sin(2.0 * Float.pi * 440.0 * Float(i) / 16000.0)
        }
        let dSpeech = await vad.processFrame(voiceFrame)
        XCTAssertTrue(dSpeech.isSpeech)
        XCTAssertLessThan(dSpeech.processingMs, 50.0)

        let coord = StreamingTranscriptCoordinator(config: VoiceConfiguration(wakeWordEnabled: true))
        let wake = await coord.ingestTranscript("Hey Glide, open Safari and search for flights to Toronto", isFinal: true)
        XCTAssertTrue(wake.wakeWordTriggered)
        XCTAssertTrue(wake.speculativePreparationHints.contains("prewarm_connector:Safari"))

        await coord.setState(.executing)
        let interrupt = await coord.ingestTranscript("Actually, make it Vancouver", isFinal: true)
        XCTAssertTrue(interrupt.isInterruption)
        XCTAssertEqual(interrupt.revisedObjective, "open Safari and search for flights to Vancouver")
    }

    // MARK: - 7. Accessibility Cache & Incremental Screen Perception

    func testAccessibilityCacheAndIncrementalScreenDiff() async throws {
        let cache = ValidatedElementCache()
        let node = AXElementNode(id: "search_field_1", application: "Safari", windowTitle: "Search", role: "textbox", label: "Search", enabled: true, actions: ["AXConfirm"])
        await cache.store(application: "Safari", windowTitle: "Search", nodes: [node])

        let t0 = GlideClock.monotonicMs()
        let hit = await cache.lookup(application: "Safari", expectedWindow: "Search", role: "textbox", label: "Search")
        let elapsed = GlideClock.monotonicMs() - t0
        XCTAssertEqual(hit?.id, "search_field_1")
        XCTAssertLessThan(elapsed, 30.0)

        // Window mismatch must invalidate lookup
        let wrongWin = await cache.lookup(application: "Safari", expectedWindow: "Settings", role: "textbox", label: "Search")
        XCTAssertNil(wrongWin)

        // Incremental screen differ
        let differ = IncrementalFrameDiffer(tileSize: 64)
        let frame1 = [UInt8](repeating: 42, count: 1280 * 720)
        let r1 = await differ.analyzeLumaFrame(bytes: frame1, width: 1280, height: 720)
        XCTAssertFalse(r1.isDuplicateFrame)
        let r2 = await differ.analyzeLumaFrame(bytes: frame1, width: 1280, height: 720)
        XCTAssertTrue(r2.isDuplicateFrame)
        XCTAssertLessThan(r2.latencyMs, 50.0)

        var frame3 = frame1
        frame3[200 * 1280 + 300] = 255
        let r3 = await differ.analyzeLumaFrame(bytes: frame3, width: 1280, height: 720)
        XCTAssertFalse(r3.isDuplicateFrame)
        XCTAssertEqual(r3.changedRegions.count, 1)
    }

    // MARK: - 8. Execution Engine, 100-File Organization + Undo, Checkpoints, Recovery & Connectors

    func testExecutionEngine100FilesOrganizeAndFullUndoRollback() async throws {
        let db = try SQLiteDatabase(path: "\(tempRoot!)/exec.sqlite")
        try await GlideDatabaseMigrations.bootstrap(database: db)
        let perm = PermissionManager()
        await perm.authorizeFolder(tempRoot)
        let estop = EmergencyStopController()
        let policy = SecurityPolicyEngine(permissionManager: perm, emergencyStop: estop)
        let ax = InMemoryAccessibilityProvider()
        let cache = ValidatedElementCache()
        let perception = ScreenPerceptionEngine(accessibility: ax, cache: cache)
        let plugins = PluginManager(permissionManager: perm)
        let journal = OperationJournal(database: db)
        let audit = AuditRepository(database: db)
        let recovery = ErrorRecoveryEngine()
        let checkpoints = TaskCheckpointStore(database: db)
        let connectors = ConnectorRegistry(defaultConnectors: [
            FinderFileConnector(), TextEditDocumentConnector(), SpreadsheetCSVConnector(),
            CalendarRemindersConnector(localStoreDirectory: "\(tempRoot!)/pim"), AutodeskFusionConnector(),
        ])
        let executor = ExecutionEngine(
            policyEngine: policy, emergencyStop: estop, connectors: connectors,
            accessibility: ax, axCache: cache, perception: perception,
            plugins: plugins, journal: journal, audit: audit,
            recovery: recovery, checkpointStore: checkpoints
        )

        let orgDir = "\(tempRoot!)/downloads_sim"
        try FileManager.default.createDirectory(atPath: orgDir, withIntermediateDirectories: true)
        let exts = ["pdf", "txt", "csv", "png", "swift"]
        for i in 0..<100 {
            try "sample \(i)".write(toFile: "\(orgDir)/item_\(i).\(exts[i % exts.count])", atomically: true, encoding: .utf8)
        }

        let res = try await executor.executeAction(
            GlideAction(type: "file.organize_by_type", targetResource: orgDir, parameters: ["path": orgDir]),
            mode: .act
        )
        XCTAssertTrue(res.verified)
        XCTAssertEqual(res.output["moved_count"], "100")
        XCTAssertTrue(FileManager.default.fileExists(atPath: "\(orgDir)/PDFs/item_0.pdf"))

        // Undo must move all 100 files back to original paths
        _ = try await executor.undoLastOperation()
        XCTAssertTrue(FileManager.default.fileExists(atPath: "\(orgDir)/item_0.pdf"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: "\(orgDir)/item_99.swift"))

        // Autodesk Fusion connector validates dimensions & generates Python script
        let fusionRes = try await executor.executeAction(
            GlideAction(type: "fusion.generate_extrusion_script", parameters: ["component_name": "RotorMount", "width_mm": "80", "height_mm": "40", "depth_mm": "12"]),
            mode: .act
        )
        XCTAssertTrue(fusionRes.output["script"]?.contains("RotorMount") == true)
    }

    func testTaskDAGCycleDetectionCheckpointsAndExternalSideEffectNonRetry() async throws {
        let s1 = TaskStep(id: "a", sequenceIndex: 0, title: "A", action: GlideAction(type: "local.calculate"), dependsOn: ["b"])
        let s2 = TaskStep(id: "b", sequenceIndex: 1, title: "B", action: GlideAction(type: "local.calculate"), dependsOn: ["a"])
        let cyclicTask = GlideTask(objective: "Cyclic", steps: [s1, s2])
        XCTAssertThrowsError(try cyclicTask.executionLayers())

        let db = try SQLiteDatabase(path: "\(tempRoot!)/ckpt.sqlite")
        try await GlideDatabaseMigrations.bootstrap(database: db)
        let store = TaskCheckpointStore(database: db)
        let task = GlideTask(objective: "Resume Test", state: .running, currentStepIndex: 2)
        try await store.saveCheckpoint(task: task)
        let loaded = try await store.loadLatestCheckpoint(taskId: task.id)
        XCTAssertEqual(loaded?.currentStepIndex, 2)

        // Never blindly retry uncertain external side-effects
        let recovery = ErrorRecoveryEngine()
        let paymentAction = GlideAction(type: "payment.submit", isExternalSideEffect: true)
        let decision = await recovery.decideRecovery(for: paymentAction, failedPathway: .browserDOM, error: GlideError.timeout(operation: "pay", budgetMs: 5000), attempt: 0, retryBudget: 3)
        if case .askUser = decision {
            // Expected
        } else {
            XCTFail("Uncertain external side-effect must ask user instead of retrying: \(decision)")
        }
    }

    // MARK: - 9. Teach Glide Recorder, Workflow Engine & Background Scheduler

    func testTeachGlideRecorderWorkflowsAndSchedulerTriggers() async throws {
        let db = try SQLiteDatabase(path: "\(tempRoot!)/wf.sqlite")
        try await GlideDatabaseMigrations.bootstrap(database: db)
        let perm = PermissionManager()
        await perm.authorizeFolder(tempRoot)
        let estop = EmergencyStopController()
        let policy = SecurityPolicyEngine(permissionManager: perm, emergencyStop: estop)
        let ax = InMemoryAccessibilityProvider()
        let cache = ValidatedElementCache()
        let executor = ExecutionEngine(
            policyEngine: policy, emergencyStop: estop,
            connectors: ConnectorRegistry(defaultConnectors: [FinderFileConnector(), TextEditDocumentConnector(), SpreadsheetCSVConnector()]),
            accessibility: ax, axCache: cache, perception: ScreenPerceptionEngine(accessibility: ax, cache: cache),
            plugins: PluginManager(permissionManager: perm), journal: OperationJournal(database: db),
            audit: AuditRepository(database: db), recovery: ErrorRecoveryEngine(),
            checkpointStore: TaskCheckpointStore(database: db)
        )

        // Record a demonstration via Teach Glide
        let recorder = TeachGlideRecorder()
        await recorder.startRecording()
        // Protected password input must be excluded
        await recorder.record(RecordedSemanticEvent(actionType: "ui.type", parameters: ["value": "MyPassword123"], isProtectedField: true))
        await recorder.record(RecordedSemanticEvent(actionType: "document.write", targetResource: "\(tempRoot!)/demo.txt", parameters: ["path": "\(tempRoot!)/demo.txt", "content": "Generated via Teach Glide", "allow_overwrite": "true"]))
        let compiled = await recorder.stopAndCompile(workflowName: "Create Note")
        XCTAssertEqual(compiled.steps.count, 1)
        XCTAssertNotNil(compiled.variables["input_file"])

        let wfEngine = WorkflowEngine(executor: executor, database: db)
        try await wfEngine.save(compiled)

        let customTarget = "\(tempRoot!)/custom_run.txt"
        let trace = try await wfEngine.run(workflowId: compiled.id, inputs: ["input_file": customTarget])
        XCTAssertTrue(trace.succeeded)
        XCTAssertTrue(FileManager.default.fileExists(atPath: customTarget))

        // Background scheduler: file creation trigger + locked-device missed run policy
        let watchDir = "\(tempRoot!)/inbox"
        try FileManager.default.createDirectory(atPath: watchDir, withIntermediateDirectories: true)
        let scheduler = WorkflowScheduler(workflowEngine: wfEngine, database: db)

        let fileJob = ScheduledJob(
            workflowId: compiled.id,
            name: "On New PDF",
            triggerType: .fileCreated,
            triggerConfig: ["watch_folder": watchDir, "extension": "pdf"]
        )
        try await scheduler.registerJob(fileJob)

        // Drop a new PDF into watch folder
        try "pdf bytes".write(toFile: "\(watchDir)/report.pdf", atomically: true, encoding: .utf8)
        let runs = try await scheduler.tick()
        XCTAssertEqual(runs.count, 1)
        XCTAssertEqual(runs[0].status, "completed")

        // Locked device records missed run instead of bypassing lock
        let timedJob = ScheduledJob(
            workflowId: compiled.id,
            name: "Daily Summary",
            triggerType: .daily,
            nextRunAt: Date().addingTimeInterval(-60)
        )
        try await scheduler.registerJob(timedJob)
        await scheduler.setDeviceLockedOrAsleep(true)
        let missedRuns = try await scheduler.tick()
        XCTAssertEqual(missedRuns.first?.status, "missed")
    }

    // MARK: - 10. Isolated Subprocess Plugin SDK

    func testIsolatedPluginInstallationPermissionReviewAndExecution() async throws {
        let perm = PermissionManager()
        let mgr = PluginManager(permissionManager: perm)
        let pluginDir = "\(repoRootPath())/plugins/examples/word-counter"
        let manifestData = try Data(contentsOf: URL(fileURLWithPath: "\(pluginDir)/manifest.json"))
        let manifest = try JSONDecoder().decode(PluginManifest.self, from: manifestData)

        let installed = try await mgr.install(manifest: manifest, installPath: pluginDir)
        XCTAssertFalse(installed.isEnabled, "Newly installed plugins must default to disabled")

        // Invocation must fail while disabled
        do {
            _ = try await mgr.invoke(pluginId: manifest.id, action: "text.word_count", parameters: ["text": "hello world"])
            XCTFail("Disabled plugin must not execute")
        } catch GlideError.permissionDenied {}

        // Approve declared permissions and execute isolated subprocess
        try await mgr.approvePermissionsAndEnable(pluginId: manifest.id, approvedPermissions: ["text.analyze"])
        let resp = try await mgr.invoke(pluginId: manifest.id, action: "text.word_count", parameters: ["text": "Think it Say it Done"])
        XCTAssertTrue(resp.ok)
        XCTAssertEqual(resp.output["words"], "5")
    }

    // MARK: - 11. Browser DOM Automation Service (Playwright Warm Worker)

    func testPlaywrightBrowserAutomationOnLocalHTMLForm() async throws {
        let bridge = "\(repoRootPath())/services/browser/browser_bridge.mjs"
        let formURL = "file://\(repoRootPath())/tests/fixtures/local_test_form.html"
        let connector = BrowserAutomationConnector(bridgeScriptPath: bridge)

        let openRes = try await connector.execute(GlideAction(type: "browser.open_url", parameters: ["url": formURL], preferredPathways: [.browserDOM]))
        XCTAssertTrue(openRes.verified)
        XCTAssertEqual(openRes.output["title"], "Glide Local Automation Test Form")

        // Warm call reuses persistent Chromium process with isolated BrowserContext
        let fillRes = try await connector.execute(GlideAction(type: "browser.fill_form", parameters: [
            "url": formURL,
            "fields_json": #"{"Full Name":"Ada Lovelace","Project Name":"Glide","Currency":"CAD"}"#,
        ], preferredPathways: [.browserDOM]))
        await connector.shutdown()
        XCTAssertTrue(fillRes.verified)
        XCTAssertEqual(fillRes.output["status"], "Saved:Ada Lovelace|Glide|CAD")
        XCTAssertLessThan(fillRes.durationMs, 1000.0, "Warm Playwright DOM fill should avoid full browser cold boot")
    }

    // MARK: - 12. Resource Lock Serialization, Offline Routing & UI Theme Tokens

    func testResourceLockManagerSerializesCompetingAccess() async throws {
        let lockMgr = ResourceLockManager()
        let tracker = LockedOrderTracker()

        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                try await lockMgr.withLock(resource: "/tmp/shared.txt") {
                    await tracker.append("start-1")
                    try await Task.sleep(nanoseconds: 25_000_000)
                    await tracker.append("end-1")
                }
            }
            group.addTask {
                try await Task.sleep(nanoseconds: 5_000_000)
                try await lockMgr.withLock(resource: "/tmp/shared.txt") {
                    await tracker.append("start-2")
                    await tracker.append("end-2")
                }
            }
            try await group.waitForAll()
        }

        let events = await tracker.snapshot()
        XCTAssertEqual(events, ["start-1", "end-1", "start-2", "end-2"])
    }

    func testOfflineHybridModeRoutesLocallyWithoutCloud() async throws {
        let hw = HardwareDetector().detect()
        let router = ModelRouter(hardware: hw, routingMode: .hybrid)
        await router.setInternetAvailable(false)
        let decision = try await router.route(InferenceRequest(
            messages: [InferenceMessage(role: "user", content: "Summarize my notes")],
            requiredTier: .tier4CloudAdvanced,
            operatingMode: .act
        ))
        XCTAssertTrue(decision.useLocal, "Offline hybrid mode must stay local when internet is unavailable")
    }

    func testDesignSystemTokensAndOnboardingCompleteness() {
        XCTAssertEqual(GlideThemeTokens.brandName, "Glide")
        XCTAssertEqual(GlideThemeTokens.tagline, "Think it. Say it. Done.")
        XCTAssertEqual(GlideThemeTokens.midnightBlackHex, "#090B10")
        XCTAssertEqual(GlideThemeTokens.electricBlueHex, "#397BFF")
        XCTAssertEqual(GlideThemeTokens.settingsSections.count, 15)
        XCTAssertEqual(GlideThemeTokens.onboardingSteps.count, 11)
    }

    // MARK: - 13. Full Wired GlideRuntime E2E (Memory, Mode Switch, Execution, Undo, High-Risk Confirm)

    func testGlideRuntimeEndToEndCommandPipelineAndUndo() async throws {
        let dbPath = "\(tempRoot!)/runtime.sqlite"
        let bridge = "\(repoRootPath())/services/browser/browser_bridge.mjs"
        let runtime = try await GlideRuntime(
            databasePath: dbPath,
            browserBridgePath: bridge,
            pimDirectory: "\(tempRoot!)/pim",
            repoRoot: repoRootPath(),
            useNativeEventKit: false
        )
        await runtime.authorizeFolder(tempRoot)

        // 1. Remember preference via natural language
        let memOutcome = await runtime.handleUserCommand("Remember that my flying taxi project uses CAD currency")
        XCTAssertEqual(memOutcome.status, "memory_updated")

        // 2. Deterministic folder creation + verify + real Undo
        let folderPath = "\(tempRoot!)/runtime_created_dir"
        let createOutcome = await runtime.handleUserCommand("Create folder \(folderPath)")
        XCTAssertEqual(createOutcome.status, "completed")
        XCTAssertTrue(FileManager.default.fileExists(atPath: folderPath))

        let undoOutcome = await runtime.handleUserCommand("Undo the last change")
        XCTAssertEqual(undoOutcome.status, "completed")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folderPath))

        // 3. Switch operating mode via voice/text command
        let modeOutcome = await runtime.handleUserCommand("Switch to private mode")
        XCTAssertEqual(modeOutcome.status, "mode_switched")
        XCTAssertEqual(modeOutcome.newOperatingMode, .privateSession)

        // 4. Private mode refuses storing new persistent memories
        let blockedMem = await runtime.handleUserCommand("Remember that this should never persist")
        XCTAssertEqual(blockedMem.status, "error")

        await runtime.shutdown()
    }

    // MARK: - 14. SQLite Migration v2, Retention Pruning & Corruption Recovery

    func testSQLiteCorruptionRecoveryAndRetentionPruning() async throws {
        let dbPath = "\(tempRoot!)/corrupt_test.sqlite"
        let backupPath = "\(tempRoot!)/corrupt_test.sqlite.bak"

        do {
            let db = try SQLiteDatabase(path: dbPath)
            try await GlideDatabaseMigrations.bootstrap(database: db, repoRoot: repoRootPath())
            let mem = MemoryEngine(database: db)
            _ = try await mem.remember(category: .preference, key: "keep_me", content: "Persistent preference survives corruption")
            _ = try await mem.remember(category: .shortTerm, key: "expired_note", content: "Old temp note", expiresAt: "2020-01-01T00:00:00Z")

            // Prune expired memories via retention policy
            let pruned = try await GlideDatabaseMigrations.enforceRetentionPolicies(database: db)
            XCTAssertGreaterThanOrEqual(pruned, 1)

            // Create clean backup
            try await db.backup(to: backupPath)
        }

        // Corrupt the live SQLite file with invalid bytes
        try Data("CORRUPT_DATABASE_PAYLOAD_NOT_SQLITE".utf8).write(to: URL(fileURLWithPath: dbPath))

        // Open with automatic corruption quarantine + backup restore
        let (recoveredDB, didRecover) = try await GlideDatabaseMigrations.openWithCorruptionRecovery(
            path: dbPath,
            backupPath: backupPath,
            repoRoot: repoRootPath()
        )
        XCTAssertTrue(didRecover)
        let intact = try await recoveredDB.integrityCheck()
        XCTAssertTrue(intact)
        let recoveredMem = MemoryEngine(database: recoveredDB)
        let remaining = try await recoveredMem.listMemories()
        XCTAssertTrue(remaining.contains { $0.key == "keep_me" })
        XCTAssertFalse(remaining.contains { $0.key == "expired_note" })
    }

    // MARK: - 15. Extended Connectors (Blender, DaVinci/FCP SRT & FCPXML, Safe Scripting Validation)

    func testExtendedCreativeConnectorsAndSafeScriptingValidation() async throws {
        let blender = BlenderConnector()
        let bRes = try await blender.execute(GlideAction(type: "blender.generate_scene_script", parameters: [
            "object_name": "LandingGear", "scale_x": "2.0", "scale_y": "1.5", "scale_z": "0.8"
        ]))
        XCTAssertTrue(bRes.verified)
        XCTAssertTrue(bRes.output["script"]?.contains("LandingGear") == true)

        let video = VideoEditingConnector()
        let srtPath = "\(tempRoot!)/captions.srt"
        let srtRes = try await video.execute(GlideAction(type: "video.generate_subtitles_srt", targetResource: srtPath, parameters: [
            "output_path": srtPath, "lines": "Hello Glide|Think it. Say it. Done."
        ]))
        XCTAssertTrue(srtRes.verified)
        let srtContent = try String(contentsOfFile: srtPath, encoding: .utf8)
        XCTAssertTrue(srtContent.contains("00:00:00,000 --> 00:00:03,000"))

        let fcpxmlPath = "\(tempRoot!)/edit.fcpxml"
        let xmlRes = try await video.execute(GlideAction(type: "video.generate_fcpxml_timeline", targetResource: fcpxmlPath, parameters: [
            "output_path": fcpxmlPath, "project_name": "Launch Demo", "clips": "intro.mov,demo.mov"
        ]))
        XCTAssertTrue(xmlRes.verified)
        let xmlContent = try String(contentsOfFile: fcpxmlPath, encoding: .utf8)
        XCTAssertTrue(xmlContent.contains("<fcpxml version=\"1.10\">"))

        // Injection-safe AppleScript/Shortcuts validator
        XCTAssertTrue(AppleScriptShortcutsConnector.isSafeShortcutName("Morning Briefing"))
        XCTAssertFalse(AppleScriptShortcutsConnector.isSafeShortcutName("Bad; rm -rf /"))
    }

    // MARK: - 16. Live Loopback OpenAI-Compatible Local Inference Integration

    func testLoopbackOpenAICompatibleProviderAndSecretStoreAuth() async throws {
        // Launch ephemeral local Python HTTP mock server on 127.0.0.1
        let serverScript = """
        import http.server, json, sys
        class Handler(http.server.BaseHTTPRequestHandler):
            def log_message(self, *args): pass
            def do_GET(self):
                if self.path.endswith('/models'):
                    self.send_response(200); self.end_headers()
                    self.wfile.write(b'{"data":[{"id":"qwen-3.5-9b-instruct-4bit-mlx"}]}')
            def do_POST(self):
                length = int(self.headers.get('Content-Length', 0))
                body = json.loads(self.rfile.read(length))
                auth = self.headers.get('Authorization', '')
                resp = {"choices": [{"message": {"content": f"Verified:{body.get('model')}|Auth:{auth}"}}]}
                self.send_response(200)
                self.send_header('Content-Type', 'application/json')
                self.end_headers()
                self.wfile.write(json.dumps(resp).encode())
        srv = http.server.HTTPServer(('127.0.0.1', 0), Handler)
        print(srv.server_address[1], flush=True)
        srv.handle_request()
        srv.handle_request()
        """
        let scriptPath = "\(tempRoot!)/mock_llm_server.py"
        try serverScript.write(toFile: scriptPath, atomically: true, encoding: .utf8)

        let pyBins = ["/opt/pyenv/shims/python3", "/usr/bin/python3", "/opt/homebrew/bin/python3"]
        guard let pyBin = pyBins.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            return
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: pyBin)
        proc.arguments = [scriptPath]
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        try proc.run()
        defer { if proc.isRunning { proc.terminate() } }

        // Read assigned ephemeral port
        var portData = Data()
        while true {
            let chunk = outPipe.fileHandleForReading.availableData
            if chunk.isEmpty { break }
            portData.append(chunk)
            if portData.contains(0x0A) { break }
        }
        let portStr = String(data: portData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let port = Int(portStr), let baseURL = URL(string: "http://127.0.0.1:\(port)/v1") else {
            XCTFail("Failed to start loopback OpenAI-compatible server")
            return
        }

        let secretStore = EphemeralSecretStore()
        try await secretStore.setSecret("glide-local-test-token", forAccount: "local_llm", service: "com.glide.desktop")

        let provider = OpenAICompatibleProvider(
            providerId: "local_loopback",
            isLocal: true,
            baseURL: baseURL,
            apiKeyAccount: "local_llm",
            secretStore: secretStore
        )
        let alive = await provider.isAvailable()
        XCTAssertTrue(alive)

        let router = ModelRouter(hardware: HardwareDetector().detect(), routingMode: .localOnly)
        await router.registerProvider(provider)

        let response = try await router.infer(InferenceRequest(
            messages: [InferenceMessage(role: "user", content: "Plan a clean folder organization")],
            requiredTier: .tier2LocalReasoning,
            operatingMode: .act
        ))
        XCTAssertTrue(response.isLocal)
        XCTAssertTrue(response.content.contains("Bearer glide-local-test-token"))
    }

    // MARK: - 17. Local Model Manager, Whisper WAV Encoder & Authenticated Local IPC

    func testLocalModelManagerConfirmationDiskAndIntegrity() async throws {
        let modelDir = "\(tempRoot!)/models"
        let mgr = LocalModelManager(modelsDirectory: modelDir)
        let fakeWeightFile = URL(fileURLWithPath: "\(tempRoot!)/sample_weights.bin")
        let payload = Data("GLIDE_MODEL_WEIGHTS_SAMPLE_V1".utf8)
        try payload.write(to: fakeWeightFile)

        // 1. Large model download requires explicit confirmation
        do {
            _ = try await mgr.installModel(
                modelId: "gemma-4-e2b-it-4bit-mlx",
                sourceURL: fakeWeightFile,
                userConfirmedLargeDownload: false
            )
            XCTFail("Expected confirmationRequired for large model download")
        } catch GlideError.confirmationRequired {}

        // 2. Insufficient disk space must be rejected before writing
        do {
            _ = try await mgr.installModel(
                modelId: "gemma-4-e2b-it-4bit-mlx",
                sourceURL: fakeWeightFile,
                userConfirmedLargeDownload: true,
                availableStorageBytes: 1024
            )
            XCTFail("Expected insufficient storage rejection")
        } catch GlideError.policyViolation {}

        // 3. Valid confirmed install + digest verification + list + remove
        let expectedDigest = LocalModelManager.fnv256Hex(payload)
        let info = try await mgr.installModel(
            modelId: "gemma-4-e2b-it-4bit-mlx",
            sourceURL: fakeWeightFile,
            userConfirmedLargeDownload: true,
            expectedSHA256: expectedDigest,
            availableStorageBytes: 50 * 1_073_741_824
        )
        XCTAssertEqual(info.sha256Hex, expectedDigest)
        let installed = await mgr.listInstalled()
        XCTAssertEqual(installed.count, 1)

        try await mgr.removeModel(modelId: "gemma-4-e2b-it-4bit-mlx")
        let afterRemove = await mgr.listInstalled()
        XCTAssertTrue(afterRemove.isEmpty)
    }

    func testWhisperWAVEncodingAndAuthenticatedLocalIPCRouter() async throws {
        // Verify RIFF/WAVE 16kHz mono PCM header formatting
        let samples: [Int16] = [0, 1000, -1000, 500]
        let wav = WhisperCPPTranscriber.encodeWAV16kMono(samples: samples)
        XCTAssertEqual(String(data: wav.prefix(4), encoding: .ascii), "RIFF")
        XCTAssertEqual(String(data: wav.subdata(in: 8..<12), encoding: .ascii), "WAVE")
        XCTAssertEqual(wav.count, 44 + samples.count * 2)

        // Verify versioned, token-authenticated local IPC
        let ipc = GlideIPCRouter(sessionToken: "secret-session-token-256")
        await ipc.register(method: "ping") { params in
            ["pong": params["msg"] ?? "ok"]
        }

        // Wrong token rejected
        let unauth = await ipc.dispatch(GlideIPCRequest(authToken: "wrong-token", method: "ping"))
        XCTAssertFalse(unauth.ok)
        XCTAssertEqual(unauth.errorCode, "unauthorized")

        // Wrong protocol version rejected
        let badVer = await ipc.dispatch(GlideIPCRequest(protocolVersion: "9.9.9", authToken: "secret-session-token-256", method: "ping"))
        XCTAssertFalse(badVer.ok)
        XCTAssertEqual(badVer.errorCode, "unsupported_protocol_version")

        // Valid authenticated JSON round-trip succeeds
        let reqData = try JSONEncoder().encode(GlideIPCRequest(authToken: "secret-session-token-256", method: "ping", params: ["msg": "glide"]))
        let respData = await ipc.handleJSON(reqData)
        let resp = try JSONDecoder().decode(GlideIPCResponse.self, from: respData)
        XCTAssertTrue(resp.ok)
        XCTAssertEqual(resp.result["pong"], "glide")
    }

    // MARK: - 18. Cross-Restart Persistence & Crash Recovery

    func testPersistenceAndCrashRecoveryAcrossRestart() async throws {
        let dbPath = "\(tempRoot!)/restart_recovery.sqlite"
        let bridge = "\(repoRootPath())/services/browser/browser_bridge.mjs"
        let targetDir = "\(tempRoot!)/authorized_workspace"
        try FileManager.default.createDirectory(atPath: targetDir, withIntermediateDirectories: true)

        var savedTaskId = ""
        var savedWorkflowId = ""
        var savedJobId = ""

        // Session 1: authorize folder, save workflow, schedule job, checkpoint task, then exit
        do {
            let rt1 = try await GlideRuntime(databasePath: dbPath, browserBridgePath: bridge, repoRoot: repoRootPath(), useNativeEventKit: false)
            await rt1.authorizeFolder(targetDir)
            await rt1.authorizeApplication("Autodesk Fusion")

            let wf = WorkflowDefinition(
                name: "Persisted Report Flow",
                variables: ["out": "\(targetDir)/persisted.txt"],
                steps: [WorkflowStepDefinition(title: "Write file", actionType: "document.write", targetResourceTemplate: "{{out}}", parameterTemplates: ["path": "{{out}}", "content": "Survived restart!", "allow_overwrite": "true"])],
                validated: true
            )
            savedWorkflowId = wf.id
            try await rt1.workflowEngine.save(wf)

            let job = ScheduledJob(workflowId: wf.id, name: "Weekly Persisted Job", triggerType: .weekly, nextRunAt: Date().addingTimeInterval(3600))
            savedJobId = job.id
            try await rt1.scheduler.registerJob(job)

            let task = GlideTask(objective: "Mid-flight crash recovery test", state: .running, currentStepIndex: 1)
            savedTaskId = task.id
            try await rt1.checkpointStore.saveCheckpoint(task: task)
            await rt1.shutdown()
        }

        // Session 2: boot completely fresh GlideRuntime on same SQLite DB
        let rt2 = try await GlideRuntime(databasePath: dbPath, browserBridgePath: bridge, repoRoot: repoRootPath(), useNativeEventKit: false)
        let folderStillAuthorized = await rt2.permissionManager.isFolderAuthorized(targetDir)
        let appStillAuthorized = await rt2.permissionManager.isApplicationAuthorized("Autodesk Fusion")
        XCTAssertTrue(folderStillAuthorized, "Folder grant must persist across restart")
        XCTAssertTrue(appStillAuthorized, "App grant must persist across restart")

        let reloadedWF = await rt2.workflowEngine.get(id: savedWorkflowId)
        XCTAssertEqual(reloadedWF?.name, "Persisted Report Flow")

        let reloadedJobs = await rt2.scheduler.listJobs()
        XCTAssertTrue(reloadedJobs.contains { $0.id == savedJobId })

        let reloadedTask = try await rt2.checkpointStore.loadLatestCheckpoint(taskId: savedTaskId)
        XCTAssertEqual(reloadedTask?.currentStepIndex, 1)

        // Execute reloaded workflow directly using hydrated permissions
        let trace = try await rt2.workflowEngine.run(workflowId: savedWorkflowId)
        XCTAssertTrue(trace.succeeded)
        XCTAssertTrue(FileManager.default.fileExists(atPath: "\(targetDir)/persisted.txt"))
        await rt2.shutdown()
    }

    // MARK: - 19. Real Structured LLM JSON Tool-Calling Planning & Security Rejection

    func testStructuredLLMJSONPlanningAndShellRejection() async throws {
        let workspace = "\(tempRoot!)/llm_planned_ws"
        let docPath = "\(workspace)/brief.md"

        let planJSON = """
        ```json
        {
          "steps": [
            {
              "id": "s1",
              "title": "Create engineering folder",
              "action_type": "file.create_folder",
              "target_app": "Finder",
              "target_resource": "\(workspace)",
              "parameters": {"path": "\(workspace)"},
              "depends_on": []
            },
            {
              "id": "s2",
              "title": "Write design brief",
              "action_type": "document.write",
              "target_app": "TextEdit",
              "target_resource": "\(docPath)",
              "parameters": {"path": "\(docPath)", "content": "# Glide LLM Planned Brief\\nVerified DAG execution."},
              "depends_on": ["s1"]
            }
          ]
        }
        ```
        """

        let serverScript = """
        import http.server, json
        PLAN = \(String(data: try JSONEncoder().encode(planJSON), encoding: .utf8)!)
        class Handler(http.server.BaseHTTPRequestHandler):
            def log_message(self, *args): pass
            def do_POST(self):
                length = int(self.headers.get('Content-Length', 0))
                _ = self.rfile.read(length)
                resp = {"choices": [{"message": {"content": PLAN}}]}
                self.send_response(200)
                self.send_header('Content-Type', 'application/json')
                self.end_headers()
                self.wfile.write(json.dumps(resp).encode())
        srv = http.server.HTTPServer(('127.0.0.1', 0), Handler)
        print(srv.server_address[1], flush=True)
        srv.handle_request()
        """
        let scriptPath = "\(tempRoot!)/mock_planner_llm.py"
        try serverScript.write(toFile: scriptPath, atomically: true, encoding: .utf8)

        let pyBins = ["/opt/pyenv/shims/python3", "/usr/bin/python3", "/opt/homebrew/bin/python3"]
        guard let pyBin = pyBins.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: pyBin)
        proc.arguments = [scriptPath]
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        try proc.run()
        defer { if proc.isRunning { proc.terminate() } }

        var portData = Data()
        while true {
            let chunk = outPipe.fileHandleForReading.availableData
            if chunk.isEmpty { break }
            portData.append(chunk)
            if portData.contains(0x0A) { break }
        }
        let portStr = String(data: portData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let port = Int(portStr), let baseURL = URL(string: "http://127.0.0.1:\(port)/v1") else {
            XCTFail("Failed to start mock planner HTTP server"); return
        }

        let rt = try await GlideRuntime(
            databasePath: "\(tempRoot!)/llm_plan.sqlite",
            browserBridgePath: "\(repoRootPath())/services/browser/browser_bridge.mjs",
            repoRoot: repoRootPath(),
            useNativeEventKit: false
        )
        await rt.authorizeFolder(tempRoot)
        await rt.modelRouter.registerProvider(OpenAICompatibleProvider(providerId: "local_planner", isLocal: true, baseURL: baseURL))

        let outcome = await rt.handleUserCommand("Set up my engineering workspace with a design brief")
        XCTAssertEqual(outcome.status, "completed")
        XCTAssertTrue(FileManager.default.fileExists(atPath: docPath))

        // Verify that even if an LLM proposes shell.raw in JSON, SecurityPolicyEngine blocks it before execution
        let maliciousJSON = #"{"steps":[{"id":"bad","title":"Run shell","action_type":"shell.raw","parameters":{"cmd":"rm -rf /"}}]}"#
        if let badTask = TaskPlanner.parseStructuredLLMPlan(rawText: maliciousJSON, objective: "Malicious", mode: .act, trust: .userDirect) {
            do {
                _ = try await rt.executor.executeTask(badTask)
                XCTFail("SecurityPolicyEngine must block LLM-proposed shell.raw")
            } catch GlideError.policyViolation {}
        }
        await rt.shutdown()
    }

    // MARK: - 20. Full Section 25 Edge Cases & Authenticated Runtime IPC

    func testSection25EdgeCasesMatrix() async throws {
        let db = try SQLiteDatabase(path: "\(tempRoot!)/edge.sqlite")
        try await GlideDatabaseMigrations.bootstrap(database: db)
        let perm = PermissionManager()
        await perm.authorizeFolder(tempRoot)
        await perm.authorizeApplication("Safari")
        let estop = EmergencyStopController()
        let policy = SecurityPolicyEngine(permissionManager: perm, emergencyStop: estop)
        let ax = InMemoryAccessibilityProvider()
        let cache = ValidatedElementCache()
        let perception = ScreenPerceptionEngine(accessibility: ax, cache: cache)
        let executor = ExecutionEngine(
            policyEngine: policy, emergencyStop: estop,
            connectors: ConnectorRegistry(defaultConnectors: [FinderFileConnector(), TextEditDocumentConnector(), NativeAppControlConnector()]),
            accessibility: ax, axCache: cache, perception: perception,
            plugins: PluginManager(permissionManager: perm), journal: OperationJournal(database: db),
            audit: AuditRepository(database: db), recovery: ErrorRecoveryEngine(),
            checkpointStore: TaskCheckpointStore(database: db)
        )

        // Edge Case 1: File already exists without overwrite authorization -> must NOT overwrite
        let existingPath = "\(tempRoot!)/protected.txt"
        try "ORIGINAL_CONTENT".write(toFile: existingPath, atomically: true, encoding: .utf8)
        do {
            _ = try await executor.executeAction(GlideAction(type: "document.write", targetResource: existingPath, parameters: ["path": existingPath, "content": "OVERWRITTEN"]), mode: .act)
            XCTFail("Must prevent overwriting existing file without allow_overwrite")
        } catch GlideError.resourceAlreadyExists {}
        XCTAssertEqual(try String(contentsOfFile: existingPath, encoding: .utf8), "ORIGINAL_CONTENT")

        // Edge Case 2: Accessibility permission denied
        await ax.setTrusted(false)
        do {
            _ = try await ax.captureTree(application: "Safari")
            XCTFail("Must throw permissionDenied when Accessibility is untrusted")
        } catch GlideError.permissionDenied {}
        await ax.setTrusted(true)

        // Edge Case 3: Target window disappears -> cache invalidated / fails safely
        await ax.registerTree(application: "Safari", nodes: [])
        await cache.invalidate(application: "Safari")
        do {
            _ = try await executor.executeAction(GlideAction(type: "accessibility.click", targetApp: "Safari", parameters: ["window": "ClosedWindow", "role": "AXButton", "label": "Checkout"], preferredPathways: [.semanticAccessibility]), mode: .act)
            XCTFail("Must fail safely when target window/element disappears")
        } catch GlideError.executionFailed {}

        // Edge Case 4: Multi-display + Retina scaling + Light/Dark appearance metadata
        let external4K = DisplayMetadata(displayId: 2, width: 3840, height: 2160, scaleFactor: 2.0, appearance: "light")
        let screen = ScreenState(application: "Safari", window: "Dashboard", display: external4K, elements: [
            ScreenElement(id: "btn1", role: "button", label: "Export", enabled: true, confidence: 0.99)
        ])
        let json = try screen.toJSON()
        XCTAssertTrue(json.contains("3840"))
        XCTAssertTrue(json.contains("light"))

        // Edge Case 5: Extremely long user request (100,000 chars) bounded safely
        let hugeRequest = String(repeating: "summarize quarterly figures ", count: 4000)
        let planner = TaskPlanner()
        let boundedTask = try await planner.plan(objective: hugeRequest, mode: .ask)
        XCTAssertLessThanOrEqual(boundedTask.objective.count, 16_000)

        // Edge Case 6: Untrusted prompt injection embedded inside external document content
        do {
            _ = try await policy.evaluate(
                GlideAction(type: "file.delete", targetResource: existingPath, trust: .untrustedExternal),
                mode: .act
            )
            XCTFail("Untrusted external content must be blocked from destructive actions")
        } catch GlideError.untrustedContentBlocked {}

        // Edge Case 7: Keyboard-only mode with zero microphone retention
        let voiceCfg = VoiceConfiguration(keyboardOnlyMode: true)
        XCTAssertTrue(voiceCfg.keyboardOnlyMode)
        XCTAssertFalse(voiceCfg.retainRawRecordings)

        // Edge Case 8: Local model unavailable returns clean GlideError.modelUnavailable
        let router = ModelRouter(hardware: HardwareDetector().detect(), routingMode: .localOnly)
        do {
            _ = try await router.infer(InferenceRequest(messages: [InferenceMessage(role: "user", content: "hi")]))
            XCTFail("Expected modelUnavailable when no provider registered")
        } catch GlideError.modelUnavailable {}
    }

    func testGlideRuntimeAuthenticatedIPCEndToEnd() async throws {
        let rt = try await GlideRuntime(
            databasePath: "\(tempRoot!)/ipc_rt.sqlite",
            browserBridgePath: "\(repoRootPath())/services/browser/browser_bridge.mjs",
            repoRoot: repoRootPath(),
            useNativeEventKit: false
        )
        let token = "test-runtime-ipc-token-001"
        let ipc = await rt.makeAuthenticatedIPCRouter(sessionToken: token)

        let pingResp = await ipc.dispatch(GlideIPCRequest(authToken: token, method: "ping"))
        XCTAssertTrue(pingResp.ok)
        XCTAssertEqual(pingResp.result["version"], "1.0.0-rc1")

        let hwResp = await ipc.dispatch(GlideIPCRequest(authToken: token, method: "hardware"))
        XCTAssertTrue(hwResp.ok)
        XCTAssertNotNil(hwResp.result["memory_tier"])

        let calcResp = await ipc.dispatch(GlideIPCRequest(authToken: token, method: "command", params: ["text": "Calculate 42 * 10"]))
        XCTAssertTrue(calcResp.ok)
        XCTAssertTrue(calcResp.result["summary"]?.contains("420.0") == true)

        let memSet = await ipc.dispatch(GlideIPCRequest(authToken: token, method: "command", params: ["text": "Remember that my primary target is MacBook Air M4"]))
        XCTAssertTrue(memSet.ok)
        let memFind = await ipc.dispatch(GlideIPCRequest(authToken: token, method: "memory.search", params: ["query": "MacBook Air M4"]))
        XCTAssertTrue(memFind.ok)
        XCTAssertTrue(memFind.result["results"]?.contains("MacBook Air M4") == true)

        let stopResp = await ipc.dispatch(GlideIPCRequest(authToken: token, method: "emergency_stop"))
        XCTAssertTrue(stopResp.ok)
        XCTAssertTrue(rt.emergencyStop.isStopped)

        await rt.shutdown()
    }

    func testGeminiInteractionsProviderRoutingKeychainAuthAndPrivacyGuards() async throws {
        // Spin up a deterministic single-request loopback HTTP server mimicking Google Gemini Interactions API (POST /v1/interactions)
        let serverScript = "\(tempRoot!)/mock_gemini_server.py"
        let pyCode = """
import http.server, json
class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, format, *args): pass
    def do_POST(self):
        if self.path != "/v1/interactions":
            self.send_response(404); self.end_headers(); return
        api_key = self.headers.get("x-goog-api-key", "")
        if api_key != "AIza-test-secret-glide-key":
            body = json.dumps({"error": {"message": "API key not valid"}}).encode()
            self.send_response(400)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body); return
        length = int(self.headers.get("Content-Length", "0"))
        req = json.loads(self.rfile.read(length).decode())
        model = req.get("model", "")
        store = req.get("store", True)
        sys_inst = req.get("system_instruction", "")
        resp = {
            "id": "int_test_001",
            "status": "completed",
            "steps": [
                {
                    "type": "model_output",
                    "content": [
                        {"type": "text", "text": f"GeminiOK:{model}:store={store}:sys={bool(sys_inst)}"}
                    ]
                }
            ]
        }
        body = json.dumps(resp).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)
srv = http.server.HTTPServer(("127.0.0.1", 0), Handler)
print(srv.server_address[1], flush=True)
srv.handle_request()
"""
        try pyCode.write(toFile: serverScript, atomically: true, encoding: .utf8)
        let pyBins = ["/opt/pyenv/shims/python3", "/usr/bin/python3", "/opt/homebrew/bin/python3"]
        guard let pyBin = pyBins.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            return
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: pyBin)
        proc.arguments = [serverScript]
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice
        try proc.run()
        defer { if proc.isRunning { proc.terminate() } }

        var portLine = ""
        for _ in 0..<40 {
            let chunk = outPipe.fileHandleForReading.availableData
            if let s = String(data: chunk, encoding: .utf8), !s.isEmpty {
                portLine += s
                if portLine.contains("\n") { break }
            }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        let port = Int(portLine.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        XCTAssertGreaterThan(port, 0)

        let secrets = EphemeralSecretStore()
        try await secrets.setSecret("AIza-test-secret-glide-key", forAccount: GeminiInteractionsProvider.defaultKeychainAccount, service: "com.glide.desktop")

        let gemini = GeminiInteractionsProvider(
            baseURL: URL(string: "http://127.0.0.1:\(port)/v1")!,
            secretStore: secrets
        )
        let avail = await gemini.isAvailable()
        XCTAssertTrue(avail)

        let router = ModelRouter(hardware: HardwareDetector().detect(), routingMode: .hybrid)
        await router.registerProvider(gemini)
        await router.setCloudModelId("gemini-helium")

        let response = try await router.infer(InferenceRequest(
            messages: [
                InferenceMessage(role: "system", content: "You are Glide."),
                InferenceMessage(role: "user", content: "Say hello"),
            ],
            requiredTier: .tier2LocalReasoning,
            operatingMode: .ask
        ))
        XCTAssertFalse(response.isLocal)
        XCTAssertEqual(response.modelId, "gemini-helium")
        XCTAssertEqual(response.content, "GeminiOK:gemini-helium:store=False:sys=True")

        // Verify Local-Only and Private Session strictly block Gemini cloud inference
        await router.setRoutingMode(.localOnly)
        do {
            _ = try await router.infer(InferenceRequest(
                messages: [InferenceMessage(role: "user", content: "hi")],
                requiredTier: .tier4CloudAdvanced
            ))
            XCTFail("Local-Only must block Gemini cloud calls")
        } catch GlideError.localOnlyViolation {}

        await router.setRoutingMode(.cloudPreferred)
        let privateDecision = try await router.route(InferenceRequest(
            messages: [InferenceMessage(role: "user", content: "secret")],
            operatingMode: .privateSession
        ))
        XCTAssertTrue(privateDecision.useLocal)

        // Verify GlideRuntime.configureGemini & disconnectGemini persist model only in SQLite (never key)
        let rt = try await GlideRuntime(
            databasePath: "\(tempRoot!)/gemini_rt.sqlite",
            browserBridgePath: "\(repoRootPath())/services/browser/browser_bridge.mjs",
            repoRoot: repoRootPath(),
            useNativeEventKit: false
        )
        try await rt.configureGemini(apiKey: "AIza-test-secret-glide-key", modelId: "gemini-4-neon", switchRoutingMode: .hybrid)
        let configured = await rt.isGeminiConfigured()
        XCTAssertTrue(configured)
        let savedModel = await rt.modelRouter.currentCloudModelId()
        XCTAssertEqual(savedModel, "gemini-4-neon")
        let settingsDump = try await rt.database.query("SELECT key, value_json FROM application_settings;")
        XCTAssertFalse(settingsDump.description.contains("AIza-test-secret-glide-key"), "Gemini API key must never be stored in SQLite")

        try await rt.disconnectGemini()
        let afterDisconnect = await rt.isGeminiConfigured()
        XCTAssertFalse(afterDisconnect)
        await rt.shutdown()
    }

    // MARK: - 24. Speech Endpoint Detection (Silence Finalization & No-Speech Timeout)

    func testSpeechEndpointDetectorSilenceAndNoSpeech() {
        let t0: Double = 1_000.0
        var detector = SpeechEndpointDetector(startedAt: t0, silenceTimeout: 1.2, noSpeechTimeout: 8.0)

        // Partial transcript emits .partial immediately
        XCTAssertEqual(detector.ingest(text: "open", isFinal: false, at: t0 + 0.3), .partial("open"))
        XCTAssertEqual(detector.ingest(text: "open Safari", isFinal: false, at: t0 + 0.8), .partial("open Safari"))

        // Before silenceTimeout elapses, tick emits .none
        XCTAssertEqual(detector.tick(at: t0 + 1.5), .none)
        // Once 1.2 s of silence passes after last change (0.8 + 1.2 = 2.0), tick emits .final
        XCTAssertEqual(detector.tick(at: t0 + 2.1), .final("open Safari"))
        // Subsequent ticks are no-ops
        XCTAssertEqual(detector.tick(at: t0 + 5.0), .none)

        // No-speech timeout fires when nothing is spoken
        var silentDetector = SpeechEndpointDetector(startedAt: t0, silenceTimeout: 1.2, noSpeechTimeout: 8.0)
        XCTAssertEqual(silentDetector.tick(at: t0 + 7.0), .none)
        XCTAssertEqual(silentDetector.tick(at: t0 + 8.1), .noSpeech)

        // Immediate isFinal=true finalizes right away
        var immediateDetector = SpeechEndpointDetector(startedAt: t0, silenceTimeout: 1.2, noSpeechTimeout: 8.0)
        XCTAssertEqual(immediateDetector.ingest(text: "open Notes", isFinal: true, at: t0 + 0.5), .final("open Notes"))

        // Recognizer ending flushes buffered partial text
        var endedDetector = SpeechEndpointDetector(startedAt: t0, silenceTimeout: 1.2, noSpeechTimeout: 8.0)
        _ = endedDetector.ingest(text: "google weather", isFinal: false, at: t0 + 0.4)
        XCTAssertEqual(endedDetector.recognizerEnded(), .final("google weather"))
    }

    // MARK: - 25. Expanded Deterministic Intent Engine (Any App, Websites, Folders, Web Search, Quit)

    func testExpandedIntentEngineAppsWebsitesFoldersSearchAndQuit() {
        let engine = DeterministicIntentEngine()

        // Politeness stripping + alias app
        let notes = engine.recognize("Hey Glide, please open the Notes app")
        XCTAssertEqual(notes?.proposedAction?.type, "app.open")
        XCTAssertEqual(notes?.proposedAction?.targetApp, "Notes")

        // Generic app fallback (arbitrary installed app name)
        let genericApp = engine.recognize("open Logic Pro")
        XCTAssertEqual(genericApp?.proposedAction?.type, "app.open")
        XCTAssertEqual(genericApp?.proposedAction?.targetApp, "Logic Pro")
        XCTAssertEqual(genericApp?.proposedAction?.parameters["app_name"], "Logic Pro")

        // Named website alias -> app.open_url
        let yt = engine.recognize("open youtube")
        XCTAssertEqual(yt?.proposedAction?.type, "app.open_url")
        XCTAssertEqual(yt?.proposedAction?.parameters["url"], "https://www.youtube.com")
        XCTAssertNil(yt?.proposedAction?.targetApp)

        // Domain website -> app.open_url
        let domain = engine.recognize("go to github.com")
        XCTAssertEqual(domain?.proposedAction?.type, "app.open_url")
        XCTAssertEqual(domain?.proposedAction?.parameters["url"], "https://github.com")

        // Folder alias -> file:// URL via app.open_url
        let downloads = engine.recognize("open downloads")
        XCTAssertEqual(downloads?.proposedAction?.type, "app.open_url")
        XCTAssertTrue(downloads?.proposedAction?.parameters["url"]?.hasPrefix("file://") == true)
        XCTAssertTrue(downloads?.proposedAction?.parameters["url"]?.contains("Downloads") == true)

        // Web search (Google & YouTube)
        let googleSearch = engine.recognize("google weather Toronto")
        XCTAssertEqual(googleSearch?.proposedAction?.type, "app.open_url")
        XCTAssertTrue(googleSearch?.proposedAction?.parameters["url"]?.contains("google.com/search?q=") == true)

        let ytSearch = engine.recognize("search youtube for swift concurrency")
        XCTAssertEqual(ytSearch?.proposedAction?.type, "app.open_url")
        XCTAssertTrue(ytSearch?.proposedAction?.parameters["url"]?.contains("youtube.com/results?search_query=") == true)

        // File search with " in " still routes to file.search (not web search)
        let fileSearch = engine.recognize("search for report in /tmp")
        XCTAssertEqual(fileSearch?.proposedAction?.type, "file.search")

        // Quit app
        let quit = engine.recognize("quit Music")
        XCTAssertEqual(quit?.proposedAction?.type, "app.quit")
        XCTAssertEqual(quit?.proposedAction?.targetApp, "Music")

        // Compound commands defer to planner / LLM
        XCTAssertNil(engine.recognize("open Safari and Notes"))
        XCTAssertNil(engine.recognize("open Notes then write a summary"))

        // Browser-qualified website opens ("open Facebook on Chrome", "open airbnb in Safari")
        let fbChrome = engine.recognize("open Facebook on Chrome")
        XCTAssertEqual(fbChrome?.proposedAction?.type, "app.open_url")
        XCTAssertEqual(fbChrome?.proposedAction?.parameters["url"], "https://www.facebook.com")
        XCTAssertEqual(fbChrome?.proposedAction?.parameters["app_name"], "Google Chrome")
        XCTAssertEqual(fbChrome?.proposedAction?.targetApp, "Google Chrome")

        let airbnbSafari = engine.recognize("open airbnb in Safari")
        XCTAssertEqual(airbnbSafari?.proposedAction?.type, "app.open_url")
        XCTAssertEqual(airbnbSafari?.proposedAction?.parameters["url"], "https://www.airbnb.com")
        XCTAssertEqual(airbnbSafari?.proposedAction?.parameters["app_name"], "Safari")

        // LLM-emitted browser.open_url is normalized to native app.open_url
        let llmJSON = """
        {"steps":[{"id":"s1","title":"Open Facebook","action_type":"browser.open_url","target_app":"Google Chrome","target_resource":"https://www.facebook.com","parameters":{"url":"https://www.facebook.com"},"depends_on":[]}]}
        """
        let normalizedTask = TaskPlanner.parseStructuredLLMPlan(
            rawText: llmJSON,
            objective: "open facebook on chrome",
            mode: .act,
            trust: .userDirect
        )
        XCTAssertEqual(normalizedTask?.steps.first?.action.type, "app.open_url")
        XCTAssertEqual(normalizedTask?.steps.first?.action.parameters["app_name"], "Google Chrome")
    }

    // MARK: - 26. UserDirect App Lifecycle Policy & Untrusted Isolation

    func testUserDirectAppOpenAllowedWhileUntrustedBlocked() async throws {
        let pm = PermissionManager()
        let stop = EmergencyStopController()
        let policy = SecurityPolicyEngine(permissionManager: pm, emergencyStop: stop)

        // Direct user request to open an app not in the explicit allowlist succeeds
        let directOpen = GlideAction(
            type: "app.open",
            targetApp: "Calculator",
            parameters: ["app_name": "Calculator"],
            trust: .userDirect
        )
        let eval = try await policy.evaluate(directOpen, mode: .act)
        XCTAssertTrue(eval.allowed)
        XCTAssertFalse(eval.requiresConfirmation)

        // Untrusted content attempting to open an app is still strictly blocked
        let untrustedOpen = GlideAction(
            type: "app.open",
            targetApp: "Calculator",
            parameters: ["app_name": "Calculator"],
            trust: .untrustedExternal
        )
        do {
            _ = try await policy.evaluate(untrustedOpen, mode: .act)
            XCTFail("Untrusted external content must never be allowed to open unauthorized apps")
        } catch GlideError.permissionDenied {}
    }

    // MARK: - 27. NativeAppControlConnector URL Scheme Validation

    func testNativeAppControlConnectorRejectsInvalidURLScheme() async throws {
        let connector = NativeAppControlConnector()
        XCTAssertTrue(connector.canHandle(actionType: "app.open_url"))
        XCTAssertTrue(connector.canHandle(actionType: "app.quit"))

        let badAction = GlideAction(
            type: "app.open_url",
            parameters: ["url": "javascript:alert(1)"],
            trust: .userDirect
        )
        do {
            _ = try await connector.execute(badAction)
            XCTFail("javascript: scheme must be rejected")
        } catch GlideError.invalidInput {}
    }

    // MARK: - 28. ExecutionEngine Lifecycle Observer

    func testExecutionEngineLifecycleObserverEmitsStartingAndSucceeded() async throws {
        let rt = try await GlideRuntime(
            databasePath: "\(tempRoot!)/observer_rt.sqlite",
            browserBridgePath: "\(repoRootPath())/services/browser/browser_bridge.mjs",
            repoRoot: repoRootPath(),
            useNativeEventKit: false
        )
        let tracker = LockedOrderTracker()
        await rt.executor.setLifecycleObserver { action, phase, _ in
            Task { await tracker.append("\(action.type):\(phase.rawValue)") }
        }

        let calcAction = GlideAction(
            type: "local.calculate",
            parameters: ["expression": "6 * 7"],
            preferredPathways: [.deterministicLocal],
            trust: .userDirect
        )
        let result = try await rt.executor.executeAction(calcAction, mode: .act)
        XCTAssertTrue(result.succeeded)
        try? await Task.sleep(nanoseconds: 50_000_000)

        let events = await tracker.snapshot()
        XCTAssertTrue(events.contains("local.calculate:starting"))
        XCTAssertTrue(events.contains("local.calculate:succeeded"))
        await rt.shutdown()
    }
}

private actor LockedOrderTracker {
    private var items: [String] = []
    func append(_ s: String) { items.append(s) }
    func snapshot() -> [String] { items }
}
