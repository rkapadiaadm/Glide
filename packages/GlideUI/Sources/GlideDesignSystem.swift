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
import SwiftUI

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
    @Published public var commandInput: String = ""
    @Published public var voiceState: VoiceAssistantState = .idle
    @Published public var operatingMode: OperatingMode = .act
    @Published public var routingMode: ModelRoutingMode = .localPreferred
    @Published public var activeTaskTitle: String = "Ready"
    @Published public var statusMessage: String = "Think it. Say it. Done."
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
    @Published public var scheduledJobs: [ScheduledJob] = []
    @Published public var jobRuns: [JobRunRecord] = []
    @Published public var localServerProbes: [LocalRuntimeProbe] = []
    @Published public var recorderState: RecorderState = .idle
    @Published public var pendingConfirmationAction: GlideAction?
    @Published public var pendingConfirmationReason: String = ""
    @Published public var authorizedFolderInput: String = ""
    @Published public var authorizedAppInput: String = "Safari"
    @Published public var cloudAPIKeyInput: String = ""
    @Published public var guidanceOverlays: [GuidanceOverlayItem] = []
    @Published public var isAccessibilityGranted: Bool = false
    @Published public var isScreenRecordingGranted: Bool = false

    private var runtime: GlideRuntime?
    private let voiceIO = MacOSVoiceIO()
    private let screenProvider = MacOSScreenCaptureProvider()
    public let emergencyStop = EmergencyStopController()

    public init() {
        self.hardware = HardwareDetector().detect()
        Task { await bootstrapRuntime() }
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
            await rt.authorizeFolder("\(home)/Downloads")
            await rt.authorizeFolder("\(home)/Documents")
            await rt.authorizeFolder(NSTemporaryDirectory())
            await rt.authorizeApplication("Finder")
            await rt.authorizeApplication("Safari")
            await rt.authorizeApplication("TextEdit")
            await refreshLiveDashboards()
            await refreshPermissionStatuses()
        } catch {
            self.statusMessage = "Runtime init error: \(error.localizedDescription)"
            self.voiceState = .error
        }
    }

    public func refreshPermissionStatuses() async {
        if let rt = runtime {
            isAccessibilityGranted = await rt.accessibility.isAccessibilityTrusted()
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
        scheduledJobs = await rt.scheduler.listJobs()
        jobRuns = await rt.scheduler.listRuns()
        recorderState = await rt.recorder.currentState()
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
            }
            statusMessage = "\(outcome.summary) (\(String(format: "%.1f", outcome.latencyMs)) ms)"
            recentSummaries.insert(statusMessage, at: 0)
            if recentSummaries.count > 25 { recentSummaries.removeLast() }
            await refreshLiveDashboards()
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
            voiceState = outcome.status == "completed" ? .completed : .error
            recentSummaries.insert(outcome.summary, at: 0)
            await refreshLiveDashboards()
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
                recentSummaries.insert(msg, at: 0)
                await refreshLiveDashboards()
            } catch {
                statusMessage = error.localizedDescription
            }
        }
    }

    public func toggleMicrophone() {
        isMicrophoneMuted.toggle()
        if isMicrophoneMuted {
            voiceIO.stopListening()
            voiceState = .idle
            waveformLevel = 0.15
        } else {
            voiceState = .listening
            do {
                try voiceIO.startListening { [weak self] text, isFinal, rms in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.waveformLevel = min(1.0, max(0.2, CGFloat(rms) * 8.0))
                        if !text.isEmpty {
                            self.commandInput = text
                            if isFinal {
                                self.submitCommand()
                            }
                        }
                    }
                }
            } catch {
                isMicrophoneMuted = true
                voiceState = .error
                statusMessage = error.localizedDescription
            }
        }
    }

    public func triggerEmergencyStop() {
        let stopMs = emergencyStop.trigger(reason: "UI Stop button")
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

    public func saveCloudAPIKeyToKeychain() {
        let secret = cloudAPIKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !secret.isEmpty else { return }
        cloudAPIKeyInput = ""
        Task {
            do {
                try await runtime?.secretStore.setSecret(secret, forAccount: "cloud_openai_key", service: "com.glide.desktop")
                statusMessage = "API key saved securely to macOS Keychain (never written to SQLite)."
            } catch {
                statusMessage = error.localizedDescription
            }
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
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(LinearGradient(colors: [.glideElectricBlue, .glideCyan], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 28, height: 28)
                    Image(systemName: "wind")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.glideMidnight)
                }
                .accessibilityLabel("Glide Logo")

                TextField("Ask or command Glide…", text: $viewModel.commandInput)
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

            // Interactive High-Risk Confirmation Banner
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
        .frame(minWidth: 580, maxWidth: 680)
        .background(Color.glideMidnight.opacity(0.95))
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .stroke(LinearGradient(colors: [.glideElectricBlue.opacity(0.6), .glideCyan.opacity(0.4)], startPoint: .leading, endPoint: .trailing), lineWidth: 1)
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

/// Main Dashboard, Workflow Studio, Scheduler, Memory, Models, Activity History, Settings, and Onboarding shell.
public struct GlideMainDashboardView: View {
    @ObservedObject var viewModel: GlideAppViewModel
    @State private var selectedTab: String = "Dashboard"

    public init(viewModel: GlideAppViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        NavigationSplitView {
            List(selection: $selectedTab) {
                Label("Dashboard", systemImage: "sparkles").tag("Dashboard")
                Label("Workflow Studio", systemImage: "flowchart").tag("Workflows")
                Label("Scheduler", systemImage: "calendar.badge.clock").tag("Scheduler")
                Label("Memory", systemImage: "brain").tag("Memory")
                Label("AI Models", systemImage: "cpu").tag("Models")
                Label("Activity History", systemImage: "clock.arrow.circlepath").tag("Activity")
                Label("Settings & Permissions", systemImage: "gearshape").tag("Settings")
                Label("Onboarding", systemImage: "checklist").tag("Onboarding")
            }
            .navigationTitle("Glide")
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch selectedTab {
                    case "Workflows":
                        workflowStudioSection
                    case "Scheduler":
                        schedulerSection
                    case "Memory":
                        memoryDashboardSection
                    case "Models":
                        modelDashboardSection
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
            .background(Color.glideMidnight)
            .foregroundColor(.glideSoftWhite)
        }
        .frame(minWidth: 960, minHeight: 640)
    }

    private var homeDashboardSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Glide — \(GlideThemeTokens.tagline)")
                .font(.largeTitle.bold())
            Text("Hardware: \(viewModel.hardware.cpuBrand) • \(String(format: "%.0f", viewModel.hardware.totalRAMGB)) GB RAM (\(viewModel.hardware.memoryTier.rawValue)) • \(viewModel.hardware.gpuDescription)")
                .font(.subheadline)
                .foregroundColor(.glideCyan)

            HStack(spacing: 14) {
                metricCard(title: "Operating Mode", value: viewModel.operatingMode.displayName, accent: .glideElectricBlue)
                metricCard(title: "AI Routing", value: viewModel.routingMode.rawValue, accent: .glideCyan)
                metricCard(title: "Memories", value: "\(viewModel.memories.count) stored", accent: .glideSuccess)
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
        VStack(alignment: .leading, spacing: 12) {
            Text("Workflow Studio & Teach Glide").font(.title.bold())
            Text("Record semantic demonstrations with Teach Glide (password/protected inputs automatically excluded) and compile them into reusable parameterized workflows.")
                .foregroundColor(.secondary)
            HStack {
                if viewModel.recorderState == .recording {
                    Button("Stop & Compile Workflow") { viewModel.stopAndCompileTeachGlide() }
                        .buttonStyle(.borderedProminent)
                        .tint(.glideError)
                } else {
                    Button("Start Teach Glide Recording") { viewModel.startTeachGlide() }
                        .buttonStyle(.borderedProminent)
                }
            }
            ForEach(viewModel.workflows) { wf in
                HStack {
                    VStack(alignment: .leading) {
                        Text(wf.name).font(.headline)
                        Text("\(wf.steps.count) step(s) • v\(wf.version) • \(wf.createdFrom)")
                            .font(.caption).foregroundColor(.secondary)
                    }
                    Spacer()
                }
                .padding(12)
                .background(Color.glideGraphite)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private var schedulerSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Background Automation & Scheduler").font(.title.bold())
            Text("Scheduled workflows respect macOS lock/sleep state and never hijack foreground input without permission.")
                .foregroundColor(.secondary)
            Text("Registered Jobs: \(viewModel.scheduledJobs.count) • Recorded Runs: \(viewModel.jobRuns.count)")
                .font(.subheadline).foregroundColor(.glideCyan)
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
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("AI Model Manager & Router").font(.title.bold())
                Spacer()
                Button("Probe Local Inference Servers") { viewModel.probeLocalModels() }
                    .buttonStyle(.borderedProminent)
            }
            Picker("Routing Policy", selection: $viewModel.routingMode) {
                ForEach(ModelRoutingMode.allCases, id: \.self) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)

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
                SecureField("Optional Cloud OpenAI-Compatible API Key (stored in Keychain)", text: $viewModel.cloudAPIKeyInput)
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
                    Text("\(model.downloadSizeMB) MB").font(.caption.monospacedDigit())
                }
                .padding(12)
                .background(Color.glideGraphite)
                .clipShape(RoundedRectangle(cornerRadius: 10))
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
            Text("Settings & Least-Privilege Permissions").font(.title.bold())
            HStack(spacing: 12) {
                metricCard(title: "Accessibility Permission", value: viewModel.isAccessibilityGranted ? "Granted" : "Not Granted", accent: viewModel.isAccessibilityGranted ? .glideSuccess : .glideWarning)
                metricCard(title: "Screen Recording", value: viewModel.isScreenRecordingGranted ? "Granted" : "Not Granted", accent: viewModel.isScreenRecordingGranted ? .glideSuccess : .glideWarning)
            }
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
