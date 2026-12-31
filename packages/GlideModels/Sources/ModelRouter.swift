import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import GlideCore
import GlideSecurity

/// User-selectable AI routing modes (Section 10).
public enum ModelRoutingMode: String, Codable, CaseIterable, Sendable {
    case localOnly = "local_only"
    case localPreferred = "local_preferred"
    case hybrid = "hybrid"
    case cloudPreferred = "cloud_preferred"
    case maxPerformance = "max_performance"
    case batterySaver = "battery_saver"
}

/// Model tiers 0-4 (Section 10).
public enum ModelTier: Int, Codable, Comparable, Sendable {
    case tier0Deterministic = 0
    case tier1LocalIntent = 1
    case tier2LocalReasoning = 2
    case tier3LocalVision = 3
    case tier4CloudAdvanced = 4

    public static func < (lhs: ModelTier, rhs: ModelTier) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

public struct ModelDescriptor: Codable, Sendable, Equatable {
    public let id: String
    public let displayName: String
    public let family: String
    public let tier: Int
    public let runtime: String
    public let quantization: String
    public let downloadSizeMB: Int
    public let estimatedMemoryMB: Int
    public let contextLength: Int
    public let capabilities: [String]
    public let license: String
    public let commercialUseAllowed: Bool
    public let requiresConfirmationToDownload: Bool
    public let sourceRepository: String

    public var isCloud: Bool {
        runtime == "cloud_openai" || runtime == "cloud_anthropic" || runtime == "cloud_gemini"
    }
}

public struct HardwareModelRecommendation: Codable, Sendable, Equatable {
    public let memoryTier: MemoryTier
    public let tier1ModelId: String
    public let tier2ModelId: String
    public let tier3ModelId: String
    public let sttModelId: String
    public let maxConcurrentLoadedModels: Int
    public let idleUnloadSeconds: Int
}

public struct InferenceMessage: Codable, Sendable, Equatable {
    public let role: String
    public let content: String
    public init(role: String, content: String) {
        self.role = role
        self.content = content
    }
}

public struct InferenceRequest: Sendable {
    public let messages: [InferenceMessage]
    public let requiredTier: ModelTier
    public let requiresVision: Bool
    public let isPrivacySensitive: Bool
    public let operatingMode: OperatingMode
    public let maxTokens: Int
    public let temperature: Double

    public init(
        messages: [InferenceMessage],
        requiredTier: ModelTier = .tier2LocalReasoning,
        requiresVision: Bool = false,
        isPrivacySensitive: Bool = false,
        operatingMode: OperatingMode = .act,
        maxTokens: Int = 512,
        temperature: Double = 0.2
    ) {
        self.messages = messages
        self.requiredTier = requiredTier
        self.requiresVision = requiresVision
        self.isPrivacySensitive = isPrivacySensitive
        self.operatingMode = operatingMode
        self.maxTokens = maxTokens
        self.temperature = temperature
    }
}

public struct InferenceResponse: Codable, Sendable, Equatable {
    public let modelId: String
    public let content: String
    public let latencyMs: Double
    public let isLocal: Bool
    public let estimatedCostUSD: Double
}

public protocol InferenceProvider: Sendable {
    var providerId: String { get }
    var isLocal: Bool { get }
    func isAvailable() async -> Bool
    func generate(modelId: String, request: InferenceRequest) async throws -> InferenceResponse
}

/// Real HTTP client for OpenAI-compatible endpoints (local SwiftLM/MLX, llama-server, Ollama, or user-configured cloud).
public struct OpenAICompatibleProvider: InferenceProvider {
    public let providerId: String
    public let isLocal: Bool
    public let baseURL: URL
    private let apiKeyAccount: String?
    private let secretStore: (any SecretStore)?

    public init(
        providerId: String,
        isLocal: Bool,
        baseURL: URL,
        apiKeyAccount: String? = nil,
        secretStore: (any SecretStore)? = nil
    ) {
        self.providerId = providerId
        self.isLocal = isLocal
        self.baseURL = baseURL
        self.apiKeyAccount = apiKeyAccount
        self.secretStore = secretStore
    }

    public func isAvailable() async -> Bool {
        var req = URLRequest(url: baseURL.appendingPathComponent("models"))
        req.timeoutInterval = 2.0
        do {
            let (_, resp) = try await URLSession.shared.data(for: req)
            return (resp as? HTTPURLResponse)?.statusCode == 200
        } catch {
            return false
        }
    }

    public func generate(modelId: String, request: InferenceRequest) async throws -> InferenceResponse {
        let start = GlideClock.monotonicMs()
        let url = baseURL.appendingPathComponent("chat/completions")
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.timeoutInterval = 60.0

        if let account = apiKeyAccount, let store = secretStore,
           let token = try await store.getSecret(forAccount: account, service: "com.glide.desktop"), !token.isEmpty {
            urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        struct Payload: Encodable {
            let model: String
            let messages: [InferenceMessage]
            let max_tokens: Int
            let temperature: Double
        }

        urlRequest.httpBody = try JSONEncoder().encode(Payload(
            model: modelId,
            messages: request.messages,
            max_tokens: request.maxTokens,
            temperature: request.temperature
        ))

        let (data, response) = try await URLSession.shared.data(for: urlRequest)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw GlideError.modelUnavailable("Provider \(providerId) returned HTTP \(code).")
        }

        struct CompletionResp: Decodable {
            struct Choice: Decodable {
                struct Msg: Decodable { let content: String }
                let message: Msg
            }
            let choices: [Choice]
        }
        let decoded = try JSONDecoder().decode(CompletionResp.self, from: data)
        let text = decoded.choices.first?.message.content ?? ""
        return InferenceResponse(
            modelId: modelId,
            content: text,
            latencyMs: GlideClock.monotonicMs() - start,
            isLocal: isLocal,
            estimatedCostUSD: isLocal ? 0.0 : 0.002
        )
    }
}

public struct GeminiModelOption: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let summary: String

    public init(id: String, name: String, summary: String) {
        self.id = id
        self.name = name
        self.summary = summary
    }
}

/// Native Google Gemini Interactions REST API (`POST /v1/interactions`) provider.
/// Reads the user's API key securely from `SecretStore` (macOS Keychain) and sends `x-goog-api-key`
/// with `store: false` by default for user privacy.
public struct GeminiInteractionsProvider: InferenceProvider {
    public static let defaultProviderId = "google_gemini"
    public static let defaultKeychainAccount = "gemini_api_key"
    public static let defaultBaseURL = URL(string: "https://generativelanguage.googleapis.com/v1")!
    public static let recommendedModels: [GeminiModelOption] = [
        GeminiModelOption(id: "gemini-helium", name: "Gemini Helium (Recommended)", summary: "Fast, token-efficient 1M default for everyday chat, coding, and agentic tasks"),
        GeminiModelOption(id: "gemini-4-neon", name: "Gemini 4 Neon", summary: "Frontier-level intelligence with fast end-to-end task completion (1M context)"),
        GeminiModelOption(id: "gemini-4-carbon", name: "Gemini 4 Carbon", summary: "Strongest frontier reasoning model for complex workflows & coding (1M context)"),
        GeminiModelOption(id: "gemini-3.5-flash-lite", name: "Gemini 3.5 Flash-Lite", summary: "Fastest, lowest-cost high-throughput execution (1M context)"),
    ]

    public let providerId: String
    public let isLocal: Bool = false
    public let baseURL: URL
    private let apiKeyAccount: String
    private let secretStore: any SecretStore
    private let storeInteractions: Bool

    public init(
        providerId: String = GeminiInteractionsProvider.defaultProviderId,
        baseURL: URL = GeminiInteractionsProvider.defaultBaseURL,
        apiKeyAccount: String = GeminiInteractionsProvider.defaultKeychainAccount,
        secretStore: any SecretStore,
        storeInteractions: Bool = false
    ) {
        self.providerId = providerId
        self.baseURL = baseURL
        self.apiKeyAccount = apiKeyAccount
        self.secretStore = secretStore
        self.storeInteractions = storeInteractions
    }

    public func isAvailable() async -> Bool {
        if let token = try? await secretStore.getSecret(forAccount: apiKeyAccount, service: "com.glide.desktop"),
           !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }
        return false
    }

    public func generate(modelId: String, request: InferenceRequest) async throws -> InferenceResponse {
        let start = GlideClock.monotonicMs()
        guard let apiKey = try await secretStore.getSecret(forAccount: apiKeyAccount, service: "com.glide.desktop"),
              !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw GlideError.modelUnavailable("Google Gemini API key is not configured. Add your key from https://aistudio.google.com/apikey in Glide > AI Models.")
        }

        let url = baseURL.appendingPathComponent("interactions")
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue(apiKey.trimmingCharacters(in: .whitespacesAndNewlines), forHTTPHeaderField: "x-goog-api-key")
        urlRequest.timeoutInterval = 60.0

        let systemMessages = request.messages.filter { $0.role == "system" }.map(\.content)
        let nonSystemMessages = request.messages.filter { $0.role != "system" }
        let inputText: String
        if nonSystemMessages.count == 1 {
            inputText = nonSystemMessages[0].content
        } else {
            inputText = nonSystemMessages.map { "\($0.role.capitalized): \($0.content)" }.joined(separator: "\n\n")
        }

        struct GenerationConfigDTO: Encodable {
            let temperature: Double
            let max_output_tokens: Int
        }
        struct CreateInteractionPayload: Encodable {
            let model: String
            let input: String
            let system_instruction: String?
            let store: Bool
            let generation_config: GenerationConfigDTO
        }

        let payload = CreateInteractionPayload(
            model: modelId,
            input: inputText,
            system_instruction: systemMessages.isEmpty ? nil : systemMessages.joined(separator: "\n"),
            store: storeInteractions,
            generation_config: GenerationConfigDTO(
                temperature: request.temperature,
                // Keep output ceiling generous (>=2048) so reasoning/thinking tokens do not truncate final text
                max_output_tokens: max(request.maxTokens, 2048)
            )
        )
        urlRequest.httpBody = try JSONEncoder().encode(payload)

        let (data, response) = try await URLSession.shared.data(for: urlRequest)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            let detail = Self.extractErrorMessage(from: data) ?? "HTTP \(code)"
            throw GlideError.modelUnavailable("Google Gemini (\(modelId)) error: \(detail)")
        }

        struct ContentItemDTO: Decodable {
            let type: String?
            let text: String?
        }
        struct StepDTO: Decodable {
            let type: String?
            let content: [ContentItemDTO]?
        }
        struct InteractionRespDTO: Decodable {
            let id: String?
            let status: String?
            let steps: [StepDTO]?
        }

        let decoded = try JSONDecoder().decode(InteractionRespDTO.self, from: data)
        let outputTexts: [String] = (decoded.steps ?? [])
            .filter { $0.type == "model_output" }
            .flatMap { $0.content ?? [] }
            .compactMap { item in
                if let text = item.text, !text.isEmpty { return text }
                return nil
            }
        let combined = outputTexts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)

        return InferenceResponse(
            modelId: modelId,
            content: combined,
            latencyMs: GlideClock.monotonicMs() - start,
            isLocal: false,
            estimatedCostUSD: 0.001
        )
    }

    private static func extractErrorMessage(from data: Data) -> String? {
        struct ErrorWrapper: Decodable {
            struct Inner: Decodable { let message: String? }
            let error: Inner?
        }
        if let wrapped = try? JSONDecoder().decode(ErrorWrapper.self, from: data),
           let msg = wrapped.error?.message, !msg.isEmpty {
            return msg
        }
        if let raw = String(data: data, encoding: .utf8), !raw.isEmpty {
            return String(raw.prefix(240))
        }
        return nil
    }
}

public struct RoutingDecision: Sendable, Equatable {
    public let selectedModelId: String
    public let selectedTier: ModelTier
    public let useLocal: Bool
    public let providerId: String
    public let rationale: String
}

/// Manages hardware-adaptive model recommendations, residency, and strict Local-Only / Privacy routing.
public actor ModelRouter {
    private var routingMode: ModelRoutingMode
    private var hardware: HardwareProfile
    private var catalog: [ModelDescriptor]
    private var providers: [String: any InferenceProvider] = [:]
    private var loadedLocalModels: Set<String> = []
    private var configuredCloudModelId: String = "gemini-helium"
    private var cloudBudgetLimitUSD: Double = 10.0
    private var cloudSpentUSD: Double = 0.0
    private var internetAvailable: Bool = true
    private var allowCloudEscalationWithExplicitApproval: Bool = false

    public init(
        hardware: HardwareProfile,
        routingMode: ModelRoutingMode = .localPreferred,
        catalog: [ModelDescriptor] = ModelRouter.defaultCatalog()
    ) {
        self.hardware = hardware
        self.routingMode = routingMode
        self.catalog = catalog
    }

    public func setRoutingMode(_ mode: ModelRoutingMode) {
        self.routingMode = mode
    }

    public func currentRoutingMode() -> ModelRoutingMode {
        routingMode
    }

    public func setCloudModelId(_ modelId: String) {
        let trimmed = modelId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            self.configuredCloudModelId = trimmed
        }
    }

    public func currentCloudModelId() -> String {
        configuredCloudModelId
    }

    public func setInternetAvailable(_ available: Bool) {
        self.internetAvailable = available
    }

    public func setCloudBudgetLimit(_ usd: Double) {
        self.cloudBudgetLimitUSD = max(0, usd)
    }

    public func registerProvider(_ provider: any InferenceProvider) {
        providers[provider.providerId] = provider
    }

    public func unregisterProvider(providerId: String) {
        providers.removeValue(forKey: providerId)
    }

    public func hasCloudProvider() -> Bool {
        providers.values.contains(where: { !$0.isLocal })
    }

    public func setModelLoaded(_ modelId: String, loaded: Bool) {
        if loaded { loadedLocalModels.insert(modelId) } else { loadedLocalModels.remove(modelId) }
    }

    /// Evicts heavy warm models on memory pressure or thermal stress (Section 8G & 2).
    public func handleMemoryOrThermalPressure(thermal: ThermalLevel) -> [String] {
        var evicted: [String] = []
        if thermal == .serious || thermal == .critical {
            for id in loadedLocalModels {
                if let desc = catalog.first(where: { $0.id == id }), desc.tier >= 2 {
                    evicted.append(id)
                }
            }
            for id in evicted { loadedLocalModels.remove(id) }
        }
        return evicted
    }

    public func recommendModels() -> HardwareModelRecommendation {
        switch hardware.memoryTier {
        case .under16GB, .tier16GB:
            return HardwareModelRecommendation(
                memoryTier: hardware.memoryTier,
                tier1ModelId: "gemma-4-e2b-it-4bit-mlx",
                tier2ModelId: "qwen-3.5-9b-instruct-4bit-mlx",
                tier3ModelId: "gemma-4-e4b-it-4bit-mlx",
                sttModelId: "whisper-base-en-q5",
                maxConcurrentLoadedModels: 1,
                idleUnloadSeconds: 300
            )
        case .tier24GB:
            return HardwareModelRecommendation(
                memoryTier: .tier24GB,
                tier1ModelId: "gemma-4-e4b-it-4bit-mlx",
                tier2ModelId: "qwen-3.5-14b-instruct-4bit-mlx",
                tier3ModelId: "gemma-4-12b-unified-4bit-mlx",
                sttModelId: "whisper-large-v3-turbo-q5",
                maxConcurrentLoadedModels: 2,
                idleUnloadSeconds: 600
            )
        case .tier32GBPlus:
            return HardwareModelRecommendation(
                memoryTier: .tier32GBPlus,
                tier1ModelId: "gemma-4-e4b-it-4bit-mlx",
                tier2ModelId: "qwen-3.8-27b-instruct-4bit-mlx",
                tier3ModelId: "gemma-4-12b-unified-4bit-mlx",
                sttModelId: "whisper-large-v3-turbo-q5",
                maxConcurrentLoadedModels: 3,
                idleUnloadSeconds: 1200
            )
        }
    }

    /// Selects a model and provider without EVER silently switching from local to cloud.
    public func route(_ request: InferenceRequest) throws -> RoutingDecision {
        let rec = recommendModels()
        let mustStayLocal = (routingMode == .localOnly)
            || !request.operatingMode.allowsCloudInference
            || request.isPrivacySensitive

        // Hard guard: never route to cloud when local-only or private
        if mustStayLocal && request.requiredTier == .tier4CloudAdvanced {
            throw GlideError.localOnlyViolation("Cloud Tier 4 inference rejected because Local-Only or Private mode is active.")
        }

        let hasLocalProvider = providers.values.contains(where: { $0.isLocal })
        let cloudProvider = providers.values.first(where: { !$0.isLocal })

        let wantCloud: Bool
        switch routingMode {
        case .localOnly:
            wantCloud = false
        case .batterySaver:
            wantCloud = false
        case .localPreferred:
            wantCloud = false // Never silently switch from local to cloud
        case .hybrid:
            wantCloud = !mustStayLocal
                && internetAvailable
                && cloudSpentUSD < cloudBudgetLimitUSD
                && cloudProvider != nil
                && (request.requiredTier == .tier4CloudAdvanced || !hasLocalProvider)
        case .cloudPreferred, .maxPerformance:
            wantCloud = !mustStayLocal && internetAvailable && cloudSpentUSD < cloudBudgetLimitUSD
        }

        if wantCloud {
            if let cloudProvider {
                return RoutingDecision(
                    selectedModelId: configuredCloudModelId,
                    selectedTier: .tier4CloudAdvanced,
                    useLocal: false,
                    providerId: cloudProvider.providerId,
                    rationale: "Routed to authorized cloud provider '\(cloudProvider.providerId)' (\(configuredCloudModelId)) under \(routingMode.rawValue) mode."
                )
            }
            if routingMode == .cloudPreferred {
                throw GlideError.modelUnavailable("No cloud provider configured; add your Gemini API key in AI Models or switch to Local routing.")
            }
        }

        // Local tier selection adapted to hardware & battery/thermal mode
        let chosenModelId: String
        let chosenTier: ModelTier
        if request.requiresVision {
            chosenModelId = rec.tier3ModelId
            chosenTier = .tier3LocalVision
        } else if routingMode == .batterySaver || request.operatingMode == .batterySaver || hardware.thermalState == .serious || hardware.thermalState == .critical || request.requiredTier == .tier1LocalIntent {
            chosenModelId = rec.tier1ModelId
            chosenTier = .tier1LocalIntent
        } else {
            chosenModelId = rec.tier2ModelId
            chosenTier = .tier2LocalReasoning
        }

        let localProviderId = providers.values.first(where: { $0.isLocal })?.providerId ?? "local_mlx"
        return RoutingDecision(
            selectedModelId: chosenModelId,
            selectedTier: chosenTier,
            useLocal: true,
            providerId: localProviderId,
            rationale: "Local \(chosenTier) model chosen for \(hardware.memoryTier.rawValue) memory tier under \(routingMode.rawValue)."
        )
    }

    public func infer(_ request: InferenceRequest) async throws -> InferenceResponse {
        let decision = try route(request)
        if !decision.useLocal && (routingMode == .localOnly || !request.operatingMode.allowsCloudInference) {
            throw GlideError.localOnlyViolation("Blocked cloud execution at dispatch gate.")
        }
        guard let provider = providers[decision.providerId] else {
            throw GlideError.modelUnavailable("Inference provider '\(decision.providerId)' is not running or registered.")
        }
        let response = try await provider.generate(modelId: decision.selectedModelId, request: request)
        if !response.isLocal {
            cloudSpentUSD += response.estimatedCostUSD
        }
        return response
    }

    public func listCatalog() -> [ModelDescriptor] {
        catalog
    }

    public static func defaultCatalog() -> [ModelDescriptor] {
        [
            ModelDescriptor(id: "gemini-helium", displayName: "Google Gemini Helium (Cloud Default)", family: "Gemini", tier: 4, runtime: "cloud_gemini", quantization: "cloud", downloadSizeMB: 0, estimatedMemoryMB: 0, contextLength: 1_048_576, capabilities: ["text", "reasoning", "planning", "tool_calling", "code", "multimodal"], license: "Google Gemini API Terms", commercialUseAllowed: true, requiresConfirmationToDownload: false, sourceRepository: "https://aistudio.google.com/apikey"),
            ModelDescriptor(id: "gemini-4-neon", displayName: "Google Gemini 4 Neon (Frontier Fast)", family: "Gemini", tier: 4, runtime: "cloud_gemini", quantization: "cloud", downloadSizeMB: 0, estimatedMemoryMB: 0, contextLength: 1_048_576, capabilities: ["text", "reasoning", "planning", "tool_calling", "code", "multimodal"], license: "Google Gemini API Terms", commercialUseAllowed: true, requiresConfirmationToDownload: false, sourceRepository: "https://aistudio.google.com/apikey"),
            ModelDescriptor(id: "gemini-4-carbon", displayName: "Google Gemini 4 Carbon (Frontier Deep Reasoning)", family: "Gemini", tier: 4, runtime: "cloud_gemini", quantization: "cloud", downloadSizeMB: 0, estimatedMemoryMB: 0, contextLength: 1_048_576, capabilities: ["text", "reasoning", "planning", "tool_calling", "code", "multimodal"], license: "Google Gemini API Terms", commercialUseAllowed: true, requiresConfirmationToDownload: false, sourceRepository: "https://aistudio.google.com/apikey"),
            ModelDescriptor(id: "gemini-3.5-flash-lite", displayName: "Google Gemini 3.5 Flash-Lite (Ultra-Fast)", family: "Gemini", tier: 4, runtime: "cloud_gemini", quantization: "cloud", downloadSizeMB: 0, estimatedMemoryMB: 0, contextLength: 1_048_576, capabilities: ["text", "intent", "tool_calling"], license: "Google Gemini API Terms", commercialUseAllowed: true, requiresConfirmationToDownload: false, sourceRepository: "https://aistudio.google.com/apikey"),
            ModelDescriptor(id: "gemma-4-e2b-it-4bit-mlx", displayName: "Gemma 4 E2B Instruct (4-bit MLX)", family: "Gemma", tier: 1, runtime: "mlx", quantization: "4-bit", downloadSizeMB: 1520, estimatedMemoryMB: 2100, contextLength: 32768, capabilities: ["text", "intent", "tool_calling"], license: "Gemma Terms of Use", commercialUseAllowed: true, requiresConfirmationToDownload: true, sourceRepository: "mlx-community/gemma-4-e2b-it-4bit"),
            ModelDescriptor(id: "gemma-4-e4b-it-4bit-mlx", displayName: "Gemma 4 E4B Instruct (4-bit MLX)", family: "Gemma", tier: 1, runtime: "mlx", quantization: "4-bit", downloadSizeMB: 2800, estimatedMemoryMB: 3600, contextLength: 32768, capabilities: ["text", "intent", "reasoning", "tool_calling"], license: "Gemma Terms of Use", commercialUseAllowed: true, requiresConfirmationToDownload: true, sourceRepository: "mlx-community/gemma-4-e4b-it-4bit"),
            ModelDescriptor(id: "qwen-3.5-9b-instruct-4bit-mlx", displayName: "Qwen 3.5 9B Instruct (4-bit MLX)", family: "Qwen", tier: 2, runtime: "mlx", quantization: "4-bit", downloadSizeMB: 5500, estimatedMemoryMB: 6800, contextLength: 65536, capabilities: ["text", "reasoning", "planning", "tool_calling", "code"], license: "Apache-2.0", commercialUseAllowed: true, requiresConfirmationToDownload: true, sourceRepository: "mlx-community/Qwen3.5-9B-Instruct-4bit"),
            ModelDescriptor(id: "qwen-3.5-14b-instruct-4bit-mlx", displayName: "Qwen 3.5 14B Instruct (4-bit MLX)", family: "Qwen", tier: 2, runtime: "mlx", quantization: "4-bit", downloadSizeMB: 8400, estimatedMemoryMB: 10200, contextLength: 65536, capabilities: ["text", "reasoning", "planning", "tool_calling", "code"], license: "Apache-2.0", commercialUseAllowed: true, requiresConfirmationToDownload: true, sourceRepository: "mlx-community/Qwen3.5-14B-Instruct-4bit"),
            ModelDescriptor(id: "qwen-3.8-27b-instruct-4bit-mlx", displayName: "Qwen 3.8 27B Instruct (4-bit MLX)", family: "Qwen", tier: 2, runtime: "mlx", quantization: "4-bit", downloadSizeMB: 15400, estimatedMemoryMB: 18200, contextLength: 131072, capabilities: ["text", "reasoning", "planning", "tool_calling", "code"], license: "Apache-2.0", commercialUseAllowed: true, requiresConfirmationToDownload: true, sourceRepository: "mlx-community/Qwen3.8-27B-Instruct-4bit"),
            ModelDescriptor(id: "gemma-4-12b-unified-4bit-mlx", displayName: "Gemma 4 12B Unified Multimodal (4-bit MLX)", family: "Gemma", tier: 3, runtime: "mlx", quantization: "4-bit", downloadSizeMB: 7400, estimatedMemoryMB: 9200, contextLength: 65536, capabilities: ["text", "vision", "audio", "screen_understanding"], license: "Gemma Terms of Use", commercialUseAllowed: true, requiresConfirmationToDownload: true, sourceRepository: "mlx-community/gemma-4-12b-it-4bit"),
            ModelDescriptor(id: "whisper-base-en-q5", displayName: "Whisper Base English (Q5_0 GGML)", family: "Whisper", tier: 1, runtime: "whispercpp", quantization: "Q5_0", downloadSizeMB: 58, estimatedMemoryMB: 180, contextLength: 0, capabilities: ["stt", "streaming_audio"], license: "MIT", commercialUseAllowed: true, requiresConfirmationToDownload: false, sourceRepository: "ggerganov/whisper.cpp"),
        ]
    }
}
