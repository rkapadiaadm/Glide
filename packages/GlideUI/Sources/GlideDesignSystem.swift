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
    @Published public var isMicrophoneMuted: Bool = false
    @Published public var waveformLevel: CGFloat = 0.15
    @Published public var recentSummaries: [String] = []
    @Published public var hardware: HardwareProfile
    @Published public var onboardingStepIndex: Int = 0
    @Published public var hasCompletedOnboarding: Bool = false

    public let emergencyStop: EmergencyStopController
    public let intentEngine: DeterministicIntentEngine

    public init(emergencyStop: EmergencyStopController = EmergencyStopController()) {
        self.emergencyStop = emergencyStop
        self.intentEngine = DeterministicIntentEngine()
        self.hardware = HardwareDetector().detect()
    }

    public func submitCommand() {
        let trimmed = commandInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        voiceState = .understanding
        activeTaskTitle = trimmed

        if let match = intentEngine.recognize(trimmed) {
            switch match.intent {
            case .emergencyStop:
                triggerEmergencyStop()
            case let .switchMode(newMode):
                operatingMode = newMode
                statusMessage = "Switched to \(newMode.displayName) mode (\(String(format: "%.2f", match.latencyMs)) ms)."
                voiceState = .completed
            case let .calculate(expr, result):
                let summary = "\(expr) = \(result) (\(String(format: "%.2f", match.latencyMs)) ms)"
                statusMessage = summary
                recentSummaries.insert(summary, at: 0)
                voiceState = .completed
            default:
                let summary = "Matched Tier 0 intent in \(String(format: "%.2f", match.latencyMs)) ms: \(trimmed)"
                statusMessage = summary
                recentSummaries.insert(summary, at: 0)
                voiceState = .completed
            }
        } else {
            statusMessage = "Queued for Task Planner (\(routingMode.rawValue)): \(trimmed)"
            recentSummaries.insert(trimmed, at: 0)
            voiceState = .planning
        }
        commandInput = ""
    }

    public func triggerEmergencyStop() {
        let stopMs = emergencyStop.trigger(reason: "UI Stop button")
        voiceState = .idle
        isPaused = false
        activeTaskTitle = "Execution Stopped"
        statusMessage = "Emergency Stop engaged in \(String(format: "%.2f", stopMs)) ms."
    }

    public func resumeAfterStop() {
        emergencyStop.reset()
        isPaused = false
        statusMessage = "Ready."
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
                // Original Glide emblem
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

                // Live voice waveform indicator
                HStack(spacing: 2) {
                    ForEach(0..<4, id: \.self) { idx in
                        Capsule()
                            .fill(viewModel.voiceState == .listening ? Color.glideCyan : Color.glideElectricBlue.opacity(0.6))
                            .frame(width: 3, height: barHeight(index: idx))
                    }
                }
                .frame(height: 18)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: viewModel.waveformLevel)

                Button(action: {
                    viewModel.isMicrophoneMuted.toggle()
                    viewModel.voiceState = viewModel.isMicrophoneMuted ? .idle : .listening
                }) {
                    Image(systemName: viewModel.isMicrophoneMuted ? "mic.slash.fill" : "mic.fill")
                        .foregroundColor(viewModel.isMicrophoneMuted ? .glideWarning : .glideCyan)
                }
                .buttonStyle(.plain)
                .help("Toggle Microphone")

                // Privacy indicator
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

                // Pause button
                Button(action: { viewModel.isPaused.toggle() }) {
                    Image(systemName: viewModel.isPaused ? "play.fill" : "pause.fill")
                        .foregroundColor(.glideWarning)
                }
                .buttonStyle(.plain)
                .help("Pause / Resume")

                // Visible global Emergency Stop button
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

/// Main Dashboard, Workflow Studio, Memory, Models, Activity History, Settings, and Onboarding shell (Section 19C-H).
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
                Label("Memory", systemImage: "brain").tag("Memory")
                Label("AI Models", systemImage: "cpu").tag("Models")
                Label("Activity History", systemImage: "clock.arrow.circlepath").tag("Activity")
                Label("Settings", systemImage: "gearshape").tag("Settings")
                Label("Onboarding", systemImage: "checklist").tag("Onboarding")
            }
            .navigationTitle("Glide")
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch selectedTab {
                    case "Workflows":
                        workflowStudioSection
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
        .frame(minWidth: 940, minHeight: 620)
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
                metricCard(title: "Emergency Stop", value: EmergencyStopController.defaultShortcutDescription, accent: .glideError)
            }

            Text("Recent Tasks")
                .font(.headline)
            if viewModel.recentSummaries.isEmpty {
                Text("No tasks executed yet. Type a command in the Floating Command Bar to begin.")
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
            Text("Build typed DAG automations with triggers, variables, conditional branches, bounded loops, and error recovery, or record a demonstration with Teach Glide.")
                .foregroundColor(.secondary)
            HStack {
                Button("Start Teach Glide Recording") { viewModel.operatingMode = .teach }
                    .buttonStyle(.borderedProminent)
                Button("Test Execute Selected Workflow") {}
                    .buttonStyle(.bordered)
            }
        }
    }

    private var memoryDashboardSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Persistent Local Memory").font(.title.bold())
            Text("Opt-in SQLite FTS5 + local semantic embeddings. Passwords, API keys, tokens, and OTPs are automatically rejected and redacted.")
                .foregroundColor(.secondary)
            Toggle("Private Session (Zero Persistent Memory & Zero Cloud)", isOn: Binding(
                get: { viewModel.operatingMode == .privateSession },
                set: { viewModel.operatingMode = $0 ? .privateSession : .act }
            ))
        }
    }

    private var modelDashboardSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("AI Model Manager & Router").font(.title.bold())
            Picker("Routing Policy", selection: $viewModel.routingMode) {
                ForEach(ModelRoutingMode.allCases, id: \.self) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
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
            Text("Audit & Activity History").font(.title.bold())
            Text("Every executed action is logged with pathway, duration, risk classification, verification outcome, and reversible undo journal linkage.")
                .foregroundColor(.secondary)
        }
    }

    private var settingsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Settings").font(.title.bold())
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
