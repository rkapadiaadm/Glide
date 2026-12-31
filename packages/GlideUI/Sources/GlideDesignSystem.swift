import Foundation
import GlideCore
import GlideSecurity
import GlideMemory
import GlideModels
import GlideVoice
import GlidePlanner
import GlideExecutor
import GlideWorkflows
import GlideScheduler
import GlideDiagnostics
import GlidePerception
import GlidePlugins
import GlideConnectors
import GlideAccessibility

/// Cross-platform brand design tokens for Project Glide (Section 19).
public enum GlideThemeTokens {
    public static let brandName = "Glide"
    public static let tagline = "Think it. Say it. Done."

    public static let midnightBlackHex = "#090B10"
    public static let graphiteHex = "#151922"
    public static let electricBlueHex = "#397BFF"
    public static let cyanHex = "#44DFFF"
    public static let softWhiteHex = "#F5F7FA"
    public static let successGreenHex = "#32D583"
    public static let warningAmberHex = "#FFB547"
    public static let errorRedHex = "#FF5C67"

    public static let settingsSections: [String] = [
        "General", "Appearance", "Voice", "AI Models", "Privacy", "Security",
        "Permissions", "Memory", "Automation", "Performance", "Cloud Providers",
        "Keyboard Shortcuts", "Plugins", "Updates", "Diagnostics"
    ]

    public static let onboardingSteps: [String] = [
        "Welcome to Glide",
        "Hardware Compatibility Check",
        "Select Local or Hybrid AI",
        "Choose Recommended AI Model",
        "Configure Microphone Access",
        "Configure Screen Recording Permissions",
        "Configure Accessibility Permissions",
        "Select Authorized Applications",
        "Configure Memory Preferences",
        "Run a Guided Test Command",
        "Complete Setup"
    ]
}

#if os(macOS) && canImport(SwiftUI)
import AppKit
import Combine
import SwiftUI
import ServiceManagement

public enum GlideAppearanceMode: String, CaseIterable, Sendable {
    case system = "System"
    case dark = "Dark"
    case light = "Light"

    public var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .dark: return .dark
        case .light: return .light
        }
    }
}

public extension Color {
    static let glideMidnight = Color(red: 0x09 / 255.0, green: 0x0B / 255.0, blue: 0x10 / 255.0)
    static let glideGraphite = Color(red: 0x15 / 255.0, green: 0x19 / 255.0, blue: 0x22 / 255.0)
    static let glideElectricBlue = Color(red: 0x39 / 255.0, green: 0x7B / 255.0, blue: 0xFF / 255.0)
    static let glideCyan = Color(red: 0x44 / 255.0, green: 0xDF / 255.0, blue: 0xFF / 255.0)
    static let glideSoftWhite = Color(red: 0xF5 / 255.0, green: 0xF7 / 255.0, blue: 0xFA / 255.0)
    static let glideSuccess = Color(red: 0x32 / 255.0, green: 0xD5 / 255.0, blue: 0x83 / 255.0)
    static let glideWarning = Color(red: 0xFF / 255.0, green: 0xB5 / 255.0, blue: 0x47 / 255.0)
    static let glideError = Color(red: 0xFF / 255.0, green: 0x5C / 255.0, blue: 0x67 / 255.0)
}

@MainActor
public final class GlideAppViewModel: ObservableObject {
    @Published public var selectedTab: String = "Dashboard"
    @Published public var commandInput: String = ""
    @Published public var voiceState: VoiceAssistantState = .idle
    @Published public var operatingMode: OperatingMode = .act
    @Published public var routingMode: ModelRoutingMode = .localPreferred
    @Published public var appearanceMode: GlideAppearanceMode = .dark
    @Published public var voiceConfig: VoiceConfiguration = VoiceConfiguration()
    @Published public var launchAtLoginEnabled: Bool = false
    @Published public var activeTaskTitle: String = "Ready"
    @Published public var statusMessage: String = "Think it. Say it. Done."
    @Published public var lastResponse: String = ""
    @Published public var showGlideCursor: Bool = true {
        didSet {
            UserDefaults.standard.set(showGlideCursor, forKey: "glide.showCursor")
            if !showGlideCursor {
                GlideCursorController.shared.hideImmediately()
            }
        }
    }
    @Published public var isPaused: Bool = false
    @Published public var isExpanded: Bool = false
    @Published public var isMicrophoneMuted: Bool = true
    @Published public var waveformLevel: CGFloat = 0.15
    @Published public var recentSummaries: [String] = []
    @Published public var hardware: HardwareProfile
    @Published public var onboardingStepIndex: Int = 0
    @Published public var hasCompletedOnboarding: Bool = false

    // Live wired state synced from GlideRuntime
    @Published public var memories: [MemoryRecord] = []
    @Published public var memoryQuery: String = ""
    @Published public var newMemoryText: String = ""
    @Published public var auditEvents: [AuditRecord] = []
    @Published public var workflows: [WorkflowDefinition] = []
    @Published public var newWorkflowName: String = ""
    @Published public var newWorkflowActionType: String = "file.create_folder"
    @Published public var newWorkflowTargetPath: String = "/tmp/glide_workflow_output"
    @Published public var scheduledJobs: [ScheduledJob] = []
    @Published public var newJobName: String = ""
    @Published public var newJobTrigger: ScheduleTriggerType = .daily
    @Published public var selectedJobWorkflowId: String = ""
    @Published public var jobRuns: [JobRunRecord] = []
    @Published public var installedPlugins: [InstalledPlugin] = []
    @Published public var localServerProbes: [LocalRuntimeProbe] = []
    @Published public var recorderState: RecorderState = .idle
    @Published public var pendingConfirmationAction: GlideAction?
    @Published public var pendingConfirmationReason: String = ""
    @Published public var authorizedFolderInput: String = ""
    @Published public var authorizedAppInput: String = "Safari"
    @Published public var cloudAPIKeyInput: String = ""
    @Published public var geminiAPIKeyInput: String = ""
    @Published public var selectedGeminiModelId: String = "gemini-helium"
    @Published public var isGeminiConfigured: Bool = false
    @Published public var geminiStatusText: String = "Not configured — paste a Google AI Studio key below"
    @Published public var isTestingGemini: Bool = false
    @Published public var guidanceOverlays: [GuidanceOverlayItem] = []
    @Published public var isAccessibilityGranted: Bool = false
    @Published public var isScreenRecordingGranted: Bool = false
    @Published public var activePermissionGrants: [PermissionGrant] = []

    private var runtime: GlideRuntime?
    private let voiceIO = MacOSVoiceIO()
    private let screenProvider = MacOSScreenCaptureProvider()
    private var resumeListeningAfterCommand: Bool = false
    public let emergencyStop = EmergencyStopController()

    public init() {
        self.hardware = HardwareDetector().detect()
        self.launchAtLoginEnabled = (SMAppService.mainApp.status == .enabled)
        if let savedCursorPref = UserDefaults.standard.object(forKey: "glide.showCursor") as? Bool {
            self.showGlideCursor = savedCursorPref
        }
        Task { await bootstrapRuntime() }
    }

    private nonisolated static func makeCursorLifecycleObserver(
        for viewModel: GlideAppViewModel
    ) -> ExecutionEngine.LifecycleObserver {
        return { action, phase, result in
            Task { @MainActor [weak viewModel] in
                guard let vm = viewModel, vm.showGlideCursor else { return }
                GlideCursorController.shared.handleActionEvent(action: action, phase: phase, result: result)
            }
        }
    }

    public func bootstrapRuntime() async {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let dbPath = "\(home)/.glide/glide.sqlite"
        let pimDir = "\(home)/.glide/pim"
        let bundleBridge = Bundle.main.resourcePath.map { "\($0)/services/browser/browser_bridge.mjs" }
        let cwdBridge = FileManager.default.currentDirectoryPath + "/services/browser/browser_bridge.mjs"
        let bridgePath = (bundleBridge != nil && FileManager.default.fileExists(atPath: bundleBridge!)) ? bundleBridge! : cwdBridge

        do {
            let rt = try await GlideRuntime(databasePath: dbPath, browserBridgePath: bridgePath, pimDirectory: pimDir)
            self.runtime = rt
            await rt.executor.setLifecycleObserver(Self.makeCursorLifecycleObserver(for: self))
            await rt.authorizeFolder("\(home)/Downloads")
            await rt.authorizeFolder("\(home)/Documents")
            await rt.authorizeFolder(NSTemporaryDirectory())
            await rt.authorizeApplication("Finder")
            await rt.authorizeApplication("Safari")
            await rt.authorizeApplication("TextEdit")
            await rt.scheduler.startBackgroundLoop(intervalSeconds: 30.0)
            if let savedModeStr = try? await rt.settings.get(String.self, forKey: "operating_mode"),
               let savedMode = OperatingMode(rawValue: savedModeStr) {
                self.operatingMode = savedMode
            }
            self.routingMode = await rt.modelRouter.currentRoutingMode()
            self.selectedGeminiModelId = await rt.modelRouter.currentCloudModelId()
            self.isGeminiConfigured = await rt.isGeminiConfigured()
            if self.isGeminiConfigured {
                self.geminiStatusText = "Connected (\(self.selectedGeminiModelId)) via macOS Keychain"
            }
            await refreshLiveDashboards()
            await refreshPermissionStatuses()
        } catch {
            self.statusMessage = "Runtime init error: \(error.localizedDescription)"
            self.voiceState = .error
        }
    }

    public func toggleLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLoginEnabled = (SMAppService.mainApp.status == .enabled)
            statusMessage = launchAtLoginEnabled ? "Glide enabled as Login Item." : "Glide removed from Login Items."
        } catch {
            launchAtLoginEnabled = (SMAppService.mainApp.status == .enabled)
            statusMessage = "Login Item update requires running from Glide.app: \(error.localizedDescription)"
        }
    }

    public func refreshPermissionStatuses() async {
        if let rt = runtime {
            isAccessibilityGranted = await rt.accessibility.isAccessibilityTrusted()
            activePermissionGrants = await rt.permissionManager.allGrants().filter(\.isActive)
        }
        isScreenRecordingGranted = screenProvider.hasScreenRecordingPermission()
    }

    public func refreshLiveDashboards() async {
        guard let rt = runtime else { return }
        if let mems = try? await rt.memoryEngine.listMemories() {
            memories = mems
        }
        if let events = try? await rt.audit.recentAuditEvents(limit: 40) {
            auditEvents = events
        }
        workflows = await rt.workflowEngine.list()
        if selectedJobWorkflowId.isEmpty, let first = workflows.first {
            selectedJobWorkflowId = first.id
        }
        scheduledJobs = await rt.scheduler.listJobs()
        jobRuns = await rt.scheduler.listRuns()
        installedPlugins = await rt.pluginManager.listPlugins()
        recorderState = await rt.recorder.currentState()
        activePermissionGrants = await rt.permissionManager.allGrants().filter(\.isActive)
    }

    public func submitCommand() {
        let trimmed = commandInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        commandInput = ""
        voiceState = .understanding
        activeTaskTitle = trimmed

        Task {
            guard let rt = runtime else {
                statusMessage = "Runtime still initializing…"
                return
            }
            await rt.setOperatingMode(operatingMode)
            await rt.modelRouter.setRoutingMode(routingMode)
            voiceState = .executing
            let outcome = await rt.handleUserCommand(trimmed)
            if let newMode = outcome.newOperatingMode {
                operatingMode = newMode
            }
            if outcome.status == "needs_confirmation" {
                pendingConfirmationAction = outcome.pendingConfirmationAction
                pendingConfirmationReason = outcome.summary
                voiceState = .waitingForConfirmation
            } else if outcome.status == "stopped" {
                voiceState = .idle
            } else if outcome.status == "error" {
                voiceState = .error
            } else {
                voiceState = .completed
                if !voiceConfig.keyboardOnlyMode && !voiceConfig.isMuted {
                    voiceIO.speak(outcome.summary, rate: voiceConfig.speechRate, locale: voiceConfig.localeIdentifier)
                }
            }
            statusMessage = "\(outcome.summary) (\(String(format: "%.1f", outcome.latencyMs)) ms)"
            lastResponse = outcome.summary
            recentSummaries.insert(statusMessage, at: 0)
            if recentSummaries.count > 25 { recentSummaries.removeLast() }
            await refreshLiveDashboards()
            resumeContinuousListeningIfNeeded()
        }
    }

    public func approvePendingAction() {
        guard let action = pendingConfirmationAction else { return }
        pendingConfirmationAction = nil
        pendingConfirmationReason = ""
        Task {
            guard let rt = runtime else { return }
            let outcome = await rt.confirmAndExecute(actionId: action.id)
            statusMessage = outcome.summary
            lastResponse = outcome.summary
            voiceState = outcome.status == "completed" ? .completed : .error
            recentSummaries.insert(outcome.summary, at: 0)
            await refreshLiveDashboards()
            resumeContinuousListeningIfNeeded()
        }
    }

    public func denyPendingAction() {
        guard let action = pendingConfirmationAction else { return }
        pendingConfirmationAction = nil
        pendingConfirmationReason = ""
        Task {
            await runtime?.denyPendingAction(actionId: action.id)
            statusMessage = "Denied high-risk action '\(action.type)'."
            voiceState = .idle
        }
    }

    public func undoLastOperation() {
        Task {
            guard let rt = runtime else { return }
            do {
                let msg = try await rt.executor.undoLastOperation()
                statusMessage = msg
                lastResponse = msg
                recentSummaries.insert(msg, at: 0)
                await refreshLiveDashboards()
            } catch {
                statusMessage = error.localizedDescription
            }
        }
    }

    public func toggleMicrophone() {
        guard !voiceConfig.keyboardOnlyMode else {
            statusMessage = "Keyboard-Only mode is enabled in Voice settings."
            return
        }
        if isMicrophoneMuted {
            startVoiceCapture()
        } else {
            resumeListeningAfterCommand = false
            voiceIO.stopListening()
            isMicrophoneMuted = true
            voiceState = .idle
            waveformLevel = 0.15
            statusMessage = "Microphone muted."
        }
    }

    /// Starts a single endpointed voice utterance: live partial transcripts stream into the command field and
    /// the final transcript is submitted automatically ~1.2 s after the user stops speaking.
    private func startVoiceCapture() {
        voiceIO.stopSpeakingImmediately()
        isMicrophoneMuted = false
        voiceState = .listening
        statusMessage = "Listening… speak a command (Glide runs it when you pause)."
        let locale = voiceConfig.localeIdentifier
        resumeListeningAfterCommand = voiceConfig.continuousConversationMode
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.voiceIO.startListening(
                    locale: locale,
                    onPartial: { [weak self] text, isFinal, rms in
                        Task { @MainActor [weak self] in
                            guard let self, !self.isMicrophoneMuted else { return }
                            self.waveformLevel = min(1.0, max(0.2, CGFloat(rms) * 8.0))
                            guard !text.isEmpty else { return }
                            self.commandInput = text
                            if isFinal {
                                self.isMicrophoneMuted = true
                                self.waveformLevel = 0.15
                                self.statusMessage = "Heard: “\(text)”"
                                self.submitCommand()
                            }
                        }
                    },
                    onNoSpeech: { [weak self] message in
                        Task { @MainActor [weak self] in
                            guard let self, !self.isMicrophoneMuted else { return }
                            self.isMicrophoneMuted = true
                            self.resumeListeningAfterCommand = false
                            self.waveformLevel = 0.15
                            self.voiceState = .idle
                            self.statusMessage = message
                        }
                    }
                )
            } catch {
                self.voiceIO.stopListening()
                self.isMicrophoneMuted = true
                self.resumeListeningAfterCommand = false
                self.waveformLevel = 0.15
                self.voiceState = .error
                self.statusMessage = error.localizedDescription
            }
        }
    }

    /// In Continuous Conversation mode, re-opens the microphone once Glide finishes speaking its reply.
    private func resumeContinuousListeningIfNeeded() {
        guard resumeListeningAfterCommand, isMicrophoneMuted, !voiceConfig.keyboardOnlyMode else { return }
        Task { @MainActor [weak self] in
            var waitedMs = 0
            while let self, self.voiceIO.isSpeaking, waitedMs < 30_000 {
                try? await Task.sleep(nanoseconds: 200_000_000)
                waitedMs += 200
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard let self, self.resumeListeningAfterCommand, self.isMicrophoneMuted else { return }
            self.startVoiceCapture()
        }
    }

    public func triggerEmergencyStop() {
        let stopMs = emergencyStop.trigger(reason: "UI Stop button")
        resumeListeningAfterCommand = false
        GlideCursorController.shared.hideImmediately()
        voiceIO.stopSpeakingImmediately()
        voiceIO.stopListening()
        isMicrophoneMuted = true
        pendingConfirmationAction = nil
        voiceState = .idle
        isPaused = false
        activeTaskTitle = "Execution Stopped"
        statusMessage = "Emergency Stop engaged in \(String(format: "%.2f", stopMs)) ms."
        Task {
            if let rt = runtime {
                _ = rt.emergencyStop.trigger(reason: "UI Stop button")
            }
        }
    }

    public func resumeAfterStop() {
        emergencyStop.reset()
        Task { runtime?.emergencyStop.reset() }
        isPaused = false
        statusMessage = "Ready."
    }

    public func searchMemories() {
        Task {
            guard let rt = runtime else { return }
            if memoryQuery.trimmingCharacters(in: .whitespaces).isEmpty {
                memories = (try? await rt.memoryEngine.listMemories()) ?? []
            } else {
                let hits = (try? await rt.memoryEngine.search(query: memoryQuery)) ?? []
                memories = hits.map(\.record)
            }
        }
    }

    public func addManualMemory() {
        let text = newMemoryText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        newMemoryText = ""
        Task {
            guard let rt = runtime else { return }
            do {
                _ = try await rt.memoryEngine.remember(
                    category: .preference,
                    key: "manual_\(Int(Date().timeIntervalSince1970))",
                    content: text,
                    operatingMode: operatingMode
                )
                await refreshLiveDashboards()
                statusMessage = "Memory saved."
            } catch {
                statusMessage = error.localizedDescription
            }
        }
    }

    public func deleteMemory(id: String) {
        Task {
            try? await runtime?.memoryEngine.deleteMemory(id: id)
            await refreshLiveDashboards()
        }
    }

    public func probeLocalModels() {
        Task {
            guard let rt = runtime else { return }
            localServerProbes = await rt.probeLocalInferenceServers()
        }
    }

    public func updateRoutingMode(_ mode: ModelRoutingMode) {
        routingMode = mode
        Task {
            await runtime?.setRoutingMode(mode)
            statusMessage = "AI routing policy set to \(mode.rawValue)."
        }
    }

    public func openGoogleAIStudio() {
        if let url = URL(string: "https://aistudio.google.com/apikey") {
            NSWorkspace.shared.open(url)
        }
    }

    public func saveAndEnableGemini() {
        let enteredKey = geminiAPIKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let modelId = selectedGeminiModelId
        geminiAPIKeyInput = ""
        // When explicitly enabling Gemini, switch from localOnly/localPreferred to hybrid so Gemini works right away
        let targetRouting: ModelRoutingMode? = (routingMode == .localOnly || routingMode == .localPreferred) ? .hybrid : nil
        Task {
            guard let rt = runtime else {
                geminiStatusText = "Runtime still initializing…"
                return
            }
            do {
                try await rt.configureGemini(
                    apiKey: enteredKey.isEmpty ? nil : enteredKey,
                    modelId: modelId,
                    switchRoutingMode: targetRouting
                )
                if let targetRouting {
                    self.routingMode = targetRouting
                }
                self.isGeminiConfigured = await rt.isGeminiConfigured()
                self.geminiStatusText = "Connected (\(modelId)) — API key stored in macOS Keychain"
                self.statusMessage = "Google Gemini (\(modelId)) enabled under \(self.routingMode.rawValue) routing."
                await refreshLiveDashboards()
            } catch {
                self.geminiStatusText = "Setup error: \(error.localizedDescription)"
                self.statusMessage = error.localizedDescription
            }
        }
    }

    public func testGeminiConnection() {
        isTestingGemini = true
        geminiStatusText = "Testing connection to Google Gemini (\(selectedGeminiModelId))…"
        Task {
            defer { self.isTestingGemini = false }
            guard let rt = runtime else { return }
            do {
                let resp = try await rt.testGeminiConnection()
                self.isGeminiConfigured = true
                self.geminiStatusText = "Verified \(resp.modelId) in \(String(format: "%.0f", resp.latencyMs)) ms: \(resp.content.prefix(80))"
                self.statusMessage = self.geminiStatusText
            } catch {
                self.geminiStatusText = "Connection test failed: \(error.localizedDescription)"
                self.statusMessage = self.geminiStatusText
            }
        }
    }

    public func disconnectGemini() {
        Task {
            guard let rt = runtime else { return }
            do {
                try await rt.disconnectGemini()
                self.isGeminiConfigured = false
                self.geminiStatusText = "Disconnected — Gemini API key removed from Keychain"
                self.statusMessage = self.geminiStatusText
                await refreshLiveDashboards()
            } catch {
                self.geminiStatusText = error.localizedDescription
            }
        }
    }

    public func saveCloudAPIKeyToKeychain() {
        let secret = cloudAPIKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !secret.isEmpty else { return }
        cloudAPIKeyInput = ""
        Task {
            do {
                try await runtime?.secretStore.setSecret(secret, forAccount: "cloud_openai_key", service: "com.glide.desktop")
                statusMessage = "OpenAI-compatible API key saved securely to macOS Keychain (never written to SQLite)."
            } catch {
                statusMessage = error.localizedDescription
            }
        }
    }

    public func createStudioWorkflow() {
        let name = newWorkflowName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let path = newWorkflowTargetPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let actionType = newWorkflowActionType
        newWorkflowName = ""
        Task {
            guard let rt = runtime else { return }
            let step = WorkflowStepDefinition(
                title: "Execute \(actionType)",
                actionType: actionType,
                targetApp: "Finder",
                targetResourceTemplate: "{{target_path}}",
                parameterTemplates: ["path": "{{target_path}}", "content": "Created by Glide Workflow Studio", "allow_overwrite": "true"]
            )
            let wf = WorkflowDefinition(
                name: name,
                description: "Created in Glide Workflow Studio",
                variables: ["target_path": path],
                steps: [step],
                validated: true,
                createdFrom: "studio"
            )
            try? await rt.workflowEngine.save(wf)
            statusMessage = "Saved workflow '\(name)' to SQLite."
            await refreshLiveDashboards()
        }
    }

    public func runWorkflow(id: String) {
        Task {
            guard let rt = runtime else { return }
            do {
                let trace = try await rt.workflowEngine.run(workflowId: id, mode: operatingMode)
                statusMessage = "Workflow completed (\(trace.stepResults.count) steps in \(String(format: "%.1f", trace.durationMs)) ms)."
                recentSummaries.insert(statusMessage, at: 0)
                await refreshLiveDashboards()
            } catch {
                statusMessage = "Workflow error: \(error.localizedDescription)"
            }
        }
    }

    public func deleteWorkflow(id: String) {
        Task {
            try? await runtime?.workflowEngine.delete(id: id)
            await refreshLiveDashboards()
        }
    }

    public func createScheduledJob() {
        let name = newJobName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !selectedJobWorkflowId.isEmpty else {
            statusMessage = "Select a workflow and enter a schedule name."
            return
        }
        newJobName = ""
        let wfId = selectedJobWorkflowId
        let trigger = newJobTrigger
        Task {
            guard let rt = runtime else { return }
            let job = ScheduledJob(
                workflowId: wfId,
                name: name,
                triggerType: trigger,
                triggerConfig: trigger == .interval ? ["interval_seconds": "3600"] : [:],
                nextRunAt: Date().addingTimeInterval(60)
            )
            try? await rt.scheduler.registerJob(job)
            statusMessage = "Scheduled '\(name)' (\(trigger.rawValue))."
            await refreshLiveDashboards()
        }
    }

    public func runSchedulerTickNow() {
        Task {
            guard let rt = runtime else { return }
            let runs = (try? await rt.scheduler.tick()) ?? []
            statusMessage = "Scheduler tick completed (\(runs.count) job run(s))."
            await refreshLiveDashboards()
        }
    }

    public func toggleJobPause(job: ScheduledJob) {
        Task {
            guard let rt = runtime else { return }
            if job.isEnabled { await rt.scheduler.pauseJob(id: job.id) }
            else { await rt.scheduler.resumeJob(id: job.id) }
            await refreshLiveDashboards()
        }
    }

    public func startTeachGlide() {
        Task {
            await runtime?.recorder.startRecording()
            operatingMode = .teach
            recorderState = .recording
            statusMessage = "Teach Glide recording active — perform actions to capture a reusable workflow."
        }
    }

    public func stopAndCompileTeachGlide() {
        Task {
            guard let rt = runtime else { return }
            let wf = await rt.recorder.stopAndCompile(workflowName: "Recorded Workflow \(workflows.count + 1)")
            try? await rt.workflowEngine.save(wf)
            recorderState = .idle
            operatingMode = .act
            statusMessage = "Compiled workflow '\(wf.name)' with \(wf.steps.count) step(s)."
            await refreshLiveDashboards()
        }
    }

    public func authorizeCustomFolder() {
        let folder = authorizedFolderInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !folder.isEmpty else { return }
        authorizedFolderInput = ""
        Task {
            await runtime?.authorizeFolder(folder)
            statusMessage = "Authorized folder: \(folder)"
            await refreshLiveDashboards()
        }
    }

    public func authorizeCustomApp() {
        let app = authorizedAppInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !app.isEmpty else { return }
        Task {
            await runtime?.authorizeApplication(app)
            statusMessage = "Authorized application: \(app)"
            await refreshLiveDashboards()
        }
    }

    public func revokeGrant(_ grant: PermissionGrant) {
        Task {
            await runtime?.revokePermission(scopeType: grant.scopeType, scopeIdentifier: grant.scopeIdentifier, capability: grant.capability)
            statusMessage = "Revoked permission for \(grant.scopeIdentifier)."
            await refreshLiveDashboards()
        }
    }
}

@MainActor
private enum GlideBrandAssetCache {
    static let emblemImage: NSImage? = {
        let candidates: [URL?] = [
            Bundle.main.url(forResource: "AppIcon-UI", withExtension: "png"),
            Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("apps/macos/Resources/AppIcon-UI.png")
        ]
        for case let url? in candidates {
            if let image = NSImage(contentsOf: url) {
                return image
            }
        }
        return nil
    }()
}

/// Reusable futuristic iridescent Glide brand emblem backed by the bundled AppIcon-UI artwork.
public struct GlideBrandEmblemView: View {
    public let size: CGFloat

    public init(size: CGFloat = 32) {
        self.size = size
    }

    public var body: some View {
        Group {
            if let image = GlideBrandAssetCache.emblemImage {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size, height: size)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.05, green: 0.09, blue: 0.20),
                                    Color(red: 0.16, green: 0.11, blue: 0.34)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Image(systemName: "bird.fill")
                        .font(.system(size: size * 0.52, weight: .semibold))
                        .foregroundStyle(
                            LinearGradient(
                                colors: [
                                    .glideCyan,
                                    .glideElectricBlue,
                                    Color(red: 0.85, green: 0.45, blue: 1.0),
                                    Color(red: 1.0, green: 0.62, blue: 0.48)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                }
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                        .stroke(Color.glideCyan.opacity(0.45), lineWidth: 0.8)
                )
                .frame(width: size, height: size)
            }
        }
        .shadow(color: Color.glideCyan.opacity(0.25), radius: 4, x: 0, y: 1)
        .accessibilityLabel("Glide Logo")
    }
}

/// AppKit-backed drag handle so borderless SwiftUI NSPanels can be dragged smoothly from
/// the grip icon, emblem, or background without interfering with TextField or buttons.
private struct GlideWindowDragHandle: NSViewRepresentable {
    final class DragNSView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .openHand)
        }

        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }

    func makeNSView(context: Context) -> DragNSView {
        let view = DragNSView()
        view.wantsLayer = false
        return view
    }

    func updateNSView(_ nsView: DragNSView, context: Context) {}
}

/// Compact Floating Command Bar positioned near top-center of the screen (Section 19A).
public struct FloatingCommandBarView: View {
    @ObservedObject var viewModel: GlideAppViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    public var onOpenDashboard: () -> Void

    public init(viewModel: GlideAppViewModel, onOpenDashboard: @escaping () -> Void = {}) {
        self.viewModel = viewModel
        self.onOpenDashboard = onOpenDashboard
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.glideSoftWhite.opacity(0.45))
                    .frame(width: 18, height: 28)
                    .overlay(GlideWindowDragHandle())
                    .help("Drag to move Glide")

                GlideBrandEmblemView(size: 32)
                    .overlay(GlideWindowDragHandle())
                    .help("Drag to move Glide")

                TextField(
                    "",
                    text: $viewModel.commandInput,
                    prompt: Text("Ask or command Glide…").foregroundColor(.glideSoftWhite.opacity(0.45))
                )
                    .textFieldStyle(.plain)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(.glideSoftWhite)
                    .onSubmit { viewModel.submitCommand() }
                    .accessibilityLabel("Glide command input")

                if viewModel.recorderState == .recording {
                    Label("REC", systemImage: "record.circle.fill")
                        .font(.caption2.bold())
                        .foregroundColor(.glideError)
                }

                HStack(spacing: 2) {
                    ForEach(0..<4, id: \.self) { idx in
                        Capsule()
                            .fill(viewModel.voiceState == .listening ? Color.glideCyan : Color.glideElectricBlue.opacity(0.6))
                            .frame(width: 3, height: barHeight(index: idx))
                    }
                }
                .frame(height: 18)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: viewModel.waveformLevel)

                Button(action: { viewModel.toggleMicrophone() }) {
                    Image(systemName: viewModel.isMicrophoneMuted ? "mic.slash.fill" : "mic.fill")
                        .foregroundColor(viewModel.isMicrophoneMuted ? .glideWarning : .glideCyan)
                }
                .buttonStyle(.plain)
                .help("Toggle Microphone")

                Label(
                    viewModel.operatingMode == .privateSession || viewModel.routingMode == .localOnly ? "Local" : "Hybrid",
                    systemImage: viewModel.operatingMode == .privateSession ? "lock.shield.fill" : "shield.lefthalf.filled"
                )
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(Color.glideGraphite)
                .foregroundColor(.glideSuccess)
                .clipShape(Capsule())

                Button(action: { viewModel.isPaused.toggle() }) {
                    Image(systemName: viewModel.isPaused ? "play.fill" : "pause.fill")
                        .foregroundColor(.glideWarning)
                }
                .buttonStyle(.plain)
                .help("Pause / Resume")

                Button(action: { viewModel.triggerEmergencyStop() }) {
                    Image(systemName: "stop.circle.fill")
                        .font(.system(size: 18))
                        .foregroundColor(.glideError)
                }
                .buttonStyle(.plain)
                .help("Emergency Stop (\(EmergencyStopController.defaultShortcutDescription))")
                .accessibilityLabel("Emergency Stop")

                Button(action: {
                    viewModel.isExpanded.toggle()
                    onOpenDashboard()
                }) {
                    Image(systemName: "rectangle.expand.vertical")
                        .foregroundColor(.glideSoftWhite.opacity(0.8))
                }
                .buttonStyle(.plain)
                .help("Expand Dashboard")
            }

            if let pending = viewModel.pendingConfirmationAction {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.glideWarning)
                    Text("Confirm high-risk '\(pending.type)': \(viewModel.pendingConfirmationReason)")
                        .font(.caption)
                        .foregroundColor(.glideSoftWhite)
                        .lineLimit(2)
                    Spacer()
                    Button("Deny") { viewModel.denyPendingAction() }
                        .buttonStyle(.bordered)
                    Button("Approve Once") { viewModel.approvePendingAction() }
                        .buttonStyle(.borderedProminent)
                        .tint(.glideError)
                }
                .padding(8)
                .background(Color.glideGraphite)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }

            if !viewModel.lastResponse.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    ScrollView {
                        Text(viewModel.lastResponse)
                            .font(.system(size: 12.5, weight: .regular))
                            .foregroundColor(.glideSoftWhite.opacity(0.92))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 180)
                    .fixedSize(horizontal: false, vertical: true)

                    Button(action: { viewModel.lastResponse = "" }) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundColor(.glideSoftWhite.opacity(0.5))
                    }
                    .buttonStyle(.plain)
                    .help("Dismiss reply")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color.glideGraphite.opacity(0.9))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }

            HStack {
                Text(viewModel.statusMessage)
                    .font(.caption)
                    .foregroundColor(.glideSoftWhite.opacity(0.75))
                    .lineLimit(1)
                Spacer()
                Picker("Mode", selection: $viewModel.operatingMode) {
                    ForEach(OperatingMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(width: 115)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(width: 640)
        .fixedSize(horizontal: false, vertical: true)
        .background(
            ZStack {
                Color.glideMidnight.opacity(0.95)
                GlideWindowDragHandle()
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .stroke(LinearGradient(colors: [.glideElectricBlue.opacity(0.6), .glideCyan.opacity(0.4)], startPoint: .leading, endPoint: .trailing), lineWidth: 1)
                .allowsHitTesting(false)
        )
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .shadow(color: .black.opacity(0.45), radius: 18, x: 0, y: 10)
    }

    private func barHeight(index: Int) -> CGFloat {
        let base: CGFloat = viewModel.voiceState == .listening ? 12 : 5
        return max(4, base * (0.6 + 0.4 * CGFloat((index % 2) + 1)) * max(0.3, viewModel.waveformLevel))
    }
}

/// On-screen click-through Guidance Overlay rendering highlighted boxes and numbered steps (Section 11).
public struct GuidanceOverlayCanvasView: View {
    @ObservedObject var viewModel: GlideAppViewModel

    public init(viewModel: GlideAppViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(viewModel.guidanceOverlays) { item in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        if let step = item.stepNumber {
                            Text("\(step)")
                                .font(.caption.bold())
                                .padding(5)
                                .background(Color.glideElectricBlue)
                                .foregroundColor(.white)
                                .clipShape(Circle())
                        }
                        Text(item.title)
                            .font(.caption.bold())
                            .foregroundColor(.glideSoftWhite)
                    }
                    Text(item.explanation)
                        .font(.caption2)
                        .foregroundColor(.glideCyan)
                }
                .padding(8)
                .background(Color.glideMidnight.opacity(0.9))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.glideCyan, lineWidth: 2))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .offset(x: item.bounds.x, y: item.bounds.y)
            }
        }
        .allowsHitTesting(false)
    }
}

/// Main Dashboard, Workflow Studio, Scheduler, Memory, Models, Plugins, Activity History, Settings, and Onboarding shell.
public struct GlideMainDashboardView: View {
    @ObservedObject var viewModel: GlideAppViewModel

    public init(viewModel: GlideAppViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        NavigationSplitView {
            List(selection: $viewModel.selectedTab) {
                Label("Dashboard", systemImage: "sparkles").tag("Dashboard")
                Label("Workflow Studio", systemImage: "flowchart").tag("Workflows")
                Label("Scheduler", systemImage: "calendar.badge.clock").tag("Scheduler")
                Label("Memory", systemImage: "brain").tag("Memory")
                Label("AI Models", systemImage: "cpu").tag("Models")
                Label("Plugins", systemImage: "puzzlepiece.extension").tag("Plugins")
                Label("Activity History", systemImage: "clock.arrow.circlepath").tag("Activity")
                Label("Settings & Permissions", systemImage: "gearshape").tag("Settings")
                Label("Onboarding", systemImage: "checklist").tag("Onboarding")
            }
            .navigationTitle("Glide")
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch viewModel.selectedTab {
                    case "Workflows":
                        workflowStudioSection
                    case "Scheduler":
                        schedulerSection
                    case "Memory":
                        memoryDashboardSection
                    case "Models":
                        modelDashboardSection
                    case "Plugins":
                        pluginsSection
                    case "Activity":
                        activityHistorySection
                    case "Settings":
                        settingsSection
                    case "Onboarding":
                        onboardingSection
                    default:
                        homeDashboardSection
                    }
                }
                .padding(24)
            }
            .background(viewModel.appearanceMode == .light ? Color(NSColor.windowBackgroundColor) : Color.glideMidnight)
            .foregroundColor(viewModel.appearanceMode == .light ? .primary : .glideSoftWhite)
        }
        .preferredColorScheme(viewModel.appearanceMode.colorScheme)
        .frame(minWidth: 980, minHeight: 660)
    }

    private var homeDashboardSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                GlideBrandEmblemView(size: 52)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Glide — \(GlideThemeTokens.tagline)")
                        .font(.largeTitle.bold())
                    Text("Hardware: \(viewModel.hardware.cpuBrand) • \(String(format: "%.0f", viewModel.hardware.totalRAMGB)) GB RAM (\(viewModel.hardware.memoryTier.rawValue)) • \(viewModel.hardware.gpuDescription)")
                        .font(.subheadline)
                        .foregroundColor(.glideCyan)
                }
            }

            HStack(spacing: 14) {
                metricCard(title: "Operating Mode", value: viewModel.operatingMode.displayName, accent: .glideElectricBlue)
                metricCard(title: "AI Routing", value: viewModel.routingMode.rawValue, accent: .glideCyan)
                metricCard(title: "Memories", value: "\(viewModel.memories.count) stored", accent: .glideSuccess)
                metricCard(title: "Workflows", value: "\(viewModel.workflows.count) saved", accent: .glideElectricBlue)
                metricCard(title: "Emergency Stop", value: EmergencyStopController.defaultShortcutDescription, accent: .glideError)
            }

            HStack {
                Text("Recent Tasks").font(.headline)
                Spacer()
                Button("Undo Last Reversible Operation") { viewModel.undoLastOperation() }
                    .buttonStyle(.bordered)
            }
            if viewModel.recentSummaries.isEmpty {
                Text("No tasks executed yet. Type or speak a command in the Floating Command Bar to begin.")
                    .foregroundColor(.secondary)
            } else {
                ForEach(viewModel.recentSummaries, id: \.self) { item in
                    Text("• \(item)")
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.glideGraphite)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
            }
        }
    }

    private var workflowStudioSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Workflow Studio & Teach Glide").font(.title.bold())
            Text("Build reusable parameterized workflows or record demonstrations with Teach Glide (protected password inputs automatically excluded).")
                .foregroundColor(.secondary)

            HStack {
                if viewModel.recorderState == .recording {
                    Button("Stop & Compile Recording") { viewModel.stopAndCompileTeachGlide() }
                        .buttonStyle(.borderedProminent)
                        .tint(.glideError)
                } else {
                    Button("Start Teach Glide Recording") { viewModel.startTeachGlide() }
                        .buttonStyle(.borderedProminent)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Create Parameterized Workflow").font(.headline)
                HStack {
                    TextField("Workflow name", text: $viewModel.newWorkflowName).textFieldStyle(.roundedBorder)
                    Picker("Action", selection: $viewModel.newWorkflowActionType) {
                        Text("Create Folder").tag("file.create_folder")
                        Text("Organize Folder by Type").tag("file.organize_by_type")
                        Text("Write Document").tag("document.write")
                        Text("Create Reminder").tag("reminders.create")
                    }
                    .frame(width: 190)
                }
                HStack {
                    TextField("Default target path / parameter", text: $viewModel.newWorkflowTargetPath).textFieldStyle(.roundedBorder)
                    Button("Save Workflow") { viewModel.createStudioWorkflow() }
                        .buttonStyle(.borderedProminent)
                }
            }
            .padding(12)
            .background(Color.glideGraphite)
            .clipShape(RoundedRectangle(cornerRadius: 12))

            ForEach(viewModel.workflows) { wf in
                HStack {
                    VStack(alignment: .leading) {
                        Text(wf.name).font(.headline)
                        Text("\(wf.steps.count) step(s) • v\(wf.version) • \(wf.createdFrom)")
                            .font(.caption).foregroundColor(.secondary)
                    }
                    Spacer()
                    Button("Run") { viewModel.runWorkflow(id: wf.id) }.buttonStyle(.borderedProminent)
                    Button(role: .destructive) { viewModel.deleteWorkflow(id: wf.id) } label: {
                        Image(systemName: "trash")
                    }.buttonStyle(.plain)
                }
                .padding(12)
                .background(Color.glideGraphite)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private var schedulerSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Background Automation & Scheduler").font(.title.bold())
                Spacer()
                Button("Run Scheduler Tick Now") { viewModel.runSchedulerTickNow() }
                    .buttonStyle(.bordered)
            }
            Text("Scheduled workflows persist in SQLite, respect macOS sleep/lock state without bypassing security, and defer foreground tasks if you are typing.")
                .foregroundColor(.secondary)

            HStack {
                TextField("Job name", text: $viewModel.newJobName).textFieldStyle(.roundedBorder)
                Picker("Trigger", selection: $viewModel.newJobTrigger) {
                    ForEach(ScheduleTriggerType.allCases, id: \.self) { t in
                        Text(t.rawValue).tag(t)
                    }
                }
                .frame(width: 150)
                Button("Schedule") { viewModel.createScheduledJob() }.buttonStyle(.borderedProminent)
            }

            ForEach(viewModel.scheduledJobs) { job in
                HStack {
                    VStack(alignment: .leading) {
                        Text(job.name).font(.headline)
                        Text("\(job.triggerType.rawValue) • Policy: \(job.missedRunPolicy.rawValue) • \(job.isEnabled ? "Active" : "Paused")")
                            .font(.caption).foregroundColor(.secondary)
                    }
                    Spacer()
                    Button(job.isEnabled ? "Pause" : "Resume") { viewModel.toggleJobPause(job: job) }
                        .buttonStyle(.bordered)
                }
                .padding(10)
                .background(Color.glideGraphite)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }

            if !viewModel.jobRuns.isEmpty {
                Text("Recent Job Executions").font(.headline)
                ForEach(viewModel.jobRuns.prefix(10)) { run in
                    HStack {
                        Text(run.status.uppercased()).font(.caption.bold()).foregroundColor(run.status == "completed" ? .glideSuccess : .glideWarning)
                        Text(String(format: "%.1f ms", run.durationMs)).font(.caption.monospacedDigit())
                        Spacer()
                        Text(run.createdAt).font(.caption2).foregroundColor(.secondary)
                    }
                    .padding(8)
                    .background(Color.glideGraphite)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            }
        }
    }

    private var memoryDashboardSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Persistent Local Memory (FTS5 + Local Embeddings)").font(.title.bold())
            Toggle("Private Session (Zero Persistent Memory & Zero Cloud)", isOn: Binding(
                get: { viewModel.operatingMode == .privateSession },
                set: { viewModel.operatingMode = $0 ? .privateSession : .act }
            ))
            HStack {
                TextField("Search memories…", text: $viewModel.memoryQuery)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { viewModel.searchMemories() }
                Button("Search") { viewModel.searchMemories() }
            }
            HStack {
                TextField("Add a preference (e.g. Use CAD currency for spreadsheets)…", text: $viewModel.newMemoryText)
                    .textFieldStyle(.roundedBorder)
                Button("Remember") { viewModel.addManualMemory() }
                    .buttonStyle(.borderedProminent)
            }
            ForEach(viewModel.memories, id: \.id) { rec in
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(rec.content).font(.body)
                        Text("\(rec.category.rawValue) • v\(rec.version) • \(rec.sourceRationale)")
                            .font(.caption).foregroundColor(.secondary)
                    }
                    Spacer()
                    Button(role: .destructive) { viewModel.deleteMemory(id: rec.id) } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.plain)
                }
                .padding(10)
                .background(Color.glideGraphite)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private var modelDashboardSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("AI Model Manager & Router").font(.title.bold())
                Spacer()
                Button("Probe Local Inference Servers") { viewModel.probeLocalModels() }
                    .buttonStyle(.bordered)
            }

            // Dedicated Google Gemini Setup Card (uses official Gemini Interactions API v1 + macOS Keychain)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Google Gemini (Cloud AI)", systemImage: "sparkles")
                        .font(.headline)
                        .foregroundColor(.glideCyan)
                    Spacer()
                    Text(viewModel.isGeminiConfigured ? "Connected" : "Not Connected")
                        .font(.caption.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(viewModel.isGeminiConfigured ? Color.glideSuccess.opacity(0.2) : Color.glideWarning.opacity(0.2))
                        .foregroundColor(viewModel.isGeminiConfigured ? .glideSuccess : .glideWarning)
                        .clipShape(Capsule())
                }

                Text("1. Open Google AI Studio and create a Gemini API key. 2. Choose your Gemini model and paste your key below (stored securely in macOS Keychain, never SQLite). 3. Click Save & Enable Gemini.")
                    .font(.caption)
                    .foregroundColor(.secondary)

                HStack(spacing: 10) {
                    Button("Get Gemini API Key (Google AI Studio)") { viewModel.openGoogleAIStudio() }
                        .buttonStyle(.bordered)
                    Picker("Gemini Model", selection: $viewModel.selectedGeminiModelId) {
                        ForEach(GeminiInteractionsProvider.recommendedModels, id: \.id) { item in
                            Text(item.name).tag(item.id)
                        }
                    }
                    .frame(maxWidth: 280)
                }

                HStack(spacing: 8) {
                    SecureField(
                        viewModel.isGeminiConfigured
                            ? "API key saved in Keychain (paste new key to replace, or click Save to update model)"
                            : "Paste Google Gemini API Key (AIza…)",
                        text: $viewModel.geminiAPIKeyInput
                    )
                    .textFieldStyle(.roundedBorder)

                    Button("Save & Enable Gemini") { viewModel.saveAndEnableGemini() }
                        .buttonStyle(.borderedProminent)

                    Button(viewModel.isTestingGemini ? "Testing…" : "Test Gemini") { viewModel.testGeminiConnection() }
                        .buttonStyle(.bordered)
                        .disabled(viewModel.isTestingGemini || !viewModel.isGeminiConfigured)

                    if viewModel.isGeminiConfigured {
                        Button("Remove", role: .destructive) { viewModel.disconnectGemini() }
                            .buttonStyle(.bordered)
                    }
                }

                Text(viewModel.geminiStatusText)
                    .font(.caption)
                    .foregroundColor(viewModel.isGeminiConfigured ? .glideSuccess : .secondary)
            }
            .padding(14)
            .background(Color.glideGraphite)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.glideElectricBlue.opacity(0.45), lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 12))

            VStack(alignment: .leading, spacing: 6) {
                Text("Routing Policy (Use Hybrid or Cloud Preferred for Gemini; Local Only blocks all cloud calls)")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Picker("Routing Policy", selection: Binding(
                    get: { viewModel.routingMode },
                    set: { viewModel.updateRoutingMode($0) }
                )) {
                    ForEach(ModelRoutingMode.allCases, id: \.self) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            }

            if !viewModel.localServerProbes.isEmpty {
                ForEach(viewModel.localServerProbes, id: \.baseURL) { probe in
                    HStack {
                        Circle().fill(probe.reachable ? Color.glideSuccess : Color.glideWarning).frame(width: 8, height: 8)
                        Text(probe.name).font(.subheadline.bold())
                        Text(probe.baseURL).font(.caption).foregroundColor(.secondary)
                        Spacer()
                        Text(probe.reachable ? "Online" : "Not running").font(.caption)
                    }
                    .padding(8)
                    .background(Color.glideGraphite)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            }

            HStack {
                SecureField("Optional Custom OpenAI-Compatible API Key (stored in Keychain)", text: $viewModel.cloudAPIKeyInput)
                    .textFieldStyle(.roundedBorder)
                Button("Save to Keychain") { viewModel.saveCloudAPIKeyToKeychain() }
            }

            ForEach(ModelRouter.defaultCatalog(), id: \.id) { model in
                HStack {
                    VStack(alignment: .leading) {
                        Text(model.displayName).font(.headline)
                        Text("Tier \(model.tier) • \(model.runtime.uppercased()) • \(model.quantization) • Est. RAM: \(model.estimatedMemoryMB) MB • License: \(model.license)")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Text(model.isCloud ? "Cloud API" : "\(model.downloadSizeMB) MB").font(.caption.monospacedDigit())
                }
                .padding(12)
                .background(Color.glideGraphite)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private var pluginsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Isolated Plugin Ecosystem").font(.title.bold())
            Text("Third-party plugins declare explicit capabilities and execute in isolated subprocesses with zero access to Keychain secrets.")
                .foregroundColor(.secondary)
            if viewModel.installedPlugins.isEmpty {
                Text("No third-party plugins installed yet. See plugins/examples/word-counter for the SDK template.")
                    .foregroundColor(.secondary)
            } else {
                ForEach(viewModel.installedPlugins, id: \.manifest.id) { plugin in
                    HStack {
                        VStack(alignment: .leading) {
                            Text("\(plugin.manifest.name) v\(plugin.manifest.version)").font(.headline)
                            Text(plugin.manifest.description).font(.caption).foregroundColor(.secondary)
                        }
                        Spacer()
                        Text(plugin.isEnabled ? "Enabled" : "Disabled").font(.caption.bold())
                            .foregroundColor(plugin.isEnabled ? .glideSuccess : .glideWarning)
                    }
                    .padding(10)
                    .background(Color.glideGraphite)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }
            }
        }
    }

    private var activityHistorySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Audit & Activity History").font(.title.bold())
                Spacer()
                Button("Undo Last Operation") { viewModel.undoLastOperation() }
                    .buttonStyle(.borderedProminent)
            }
            ForEach(viewModel.auditEvents, id: \.id) { ev in
                HStack {
                    Text(ev.eventType).font(.caption.bold()).foregroundColor(.glideCyan)
                    Text(ev.subject).font(.caption)
                    Spacer()
                    Text(ev.createdAt).font(.caption2).foregroundColor(.secondary)
                }
                .padding(8)
                .background(Color.glideGraphite)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    private var settingsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Settings, Voice, Appearance & Permissions").font(.title.bold())

            HStack(spacing: 12) {
                metricCard(title: "Accessibility Permission", value: viewModel.isAccessibilityGranted ? "Granted" : "Not Granted", accent: viewModel.isAccessibilityGranted ? .glideSuccess : .glideWarning)
                metricCard(title: "Screen Recording", value: viewModel.isScreenRecordingGranted ? "Granted" : "Not Granted", accent: viewModel.isScreenRecordingGranted ? .glideSuccess : .glideWarning)
            }

            HStack(spacing: 16) {
                Picker("Appearance", selection: $viewModel.appearanceMode) {
                    ForEach(GlideAppearanceMode.allCases, id: \.self) { m in Text(m.rawValue).tag(m) }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 280)

                Toggle("Launch Glide at Login", isOn: Binding(
                    get: { viewModel.launchAtLoginEnabled },
                    set: { viewModel.toggleLaunchAtLogin($0) }
                ))

                Toggle("Show Glide Cursor", isOn: $viewModel.showGlideCursor)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Voice Controls").font(.headline)
                Toggle("Keyboard-Only Mode (Disable Microphone & Spoken Responses)", isOn: $viewModel.voiceConfig.keyboardOnlyMode)
                Toggle("Wake Word ('Hey Glide')", isOn: $viewModel.voiceConfig.wakeWordEnabled)
                HStack {
                    Text("Speech Speed")
                    Slider(value: $viewModel.voiceConfig.speechRate, in: 0.25...0.75)
                }
            }
            .padding(12)
            .background(Color.glideGraphite)
            .clipShape(RoundedRectangle(cornerRadius: 10))

            HStack {
                TextField("Authorize folder path (e.g. ~/Projects)", text: $viewModel.authorizedFolderInput)
                    .textFieldStyle(.roundedBorder)
                Button("Authorize Folder") { viewModel.authorizeCustomFolder() }
            }
            HStack {
                TextField("Authorize application name (e.g. Autodesk Fusion)", text: $viewModel.authorizedAppInput)
                    .textFieldStyle(.roundedBorder)
                Button("Authorize App") { viewModel.authorizeCustomApp() }
            }

            if !viewModel.activePermissionGrants.isEmpty {
                Text("Active Persisted Grants (\(viewModel.activePermissionGrants.count))").font(.headline)
                ForEach(viewModel.activePermissionGrants, id: \.id) { grant in
                    HStack {
                        Text("[\(grant.scopeType.rawValue)] \(grant.scopeIdentifier)").font(.caption)
                        Spacer()
                        Button("Revoke") { viewModel.revokeGrant(grant) }
                            .buttonStyle(.bordered)
                    }
                    .padding(8)
                    .background(Color.glideGraphite)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 180))], spacing: 10) {
                ForEach(GlideThemeTokens.settingsSections, id: \.self) { section in
                    Text(section)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.glideGraphite)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
            }
        }
    }

    private var onboardingSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("First-Launch Onboarding (\(viewModel.onboardingStepIndex + 1) / \(GlideThemeTokens.onboardingSteps.count))")
                .font(.title.bold())
            ForEach(Array(GlideThemeTokens.onboardingSteps.enumerated()), id: \.offset) { idx, title in
                HStack {
                    Image(systemName: idx <= viewModel.onboardingStepIndex ? "checkmark.circle.fill" : "circle")
                        .foregroundColor(idx <= viewModel.onboardingStepIndex ? .glideSuccess : .secondary)
                    Text("\(idx + 1). \(title)")
                }
            }
            HStack {
                Button("Previous") { viewModel.onboardingStepIndex = max(0, viewModel.onboardingStepIndex - 1) }
                Button("Run Guided Test Command") {
                    viewModel.commandInput = "Calculate (125 * 4) + 50 / 2"
                    viewModel.submitCommand()
                }
                .buttonStyle(.bordered)
                Button("Next") {
                    if viewModel.onboardingStepIndex + 1 < GlideThemeTokens.onboardingSteps.count {
                        viewModel.onboardingStepIndex += 1
                    } else {
                        viewModel.hasCompletedOnboarding = true
                    }
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private func metricCard(title: String, value: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption).foregroundColor(.secondary)
            Text(value).font(.headline).foregroundColor(accent)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.glideGraphite)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}
#endif
