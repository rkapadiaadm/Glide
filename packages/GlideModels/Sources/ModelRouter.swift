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

    public func setInternetAvailable(_ available: Bool) {
        self.internetAvailable = available
    }

    public func setCloudBudgetLimit(_ usd: Double) {
        self.cloudBudgetLimitUSD = max(0, usd)
    }

    public func registerProvider(_ provider: any InferenceProvider) {
        providers[provider.providerId] = provider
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

        let wantCloud: Bool
        switch routingMode {
        case .localOnly:
            wantCloud = false
        case .batterySaver:
            wantCloud = false
        case .localPreferred:
            wantCloud = false // Never silently switch from local to cloud
        case .hybrid:
            wantCloud = !mustStayLocal && request.requiredTier == .tier4CloudAdvanced && internetAvailable && cloudSpentUSD < cloudBudgetLimitUSD
        case .cloudPreferred, .maxPerformance:
            wantCloud = !mustStayLocal && internetAvailable && cloudSpentUSD < cloudBudgetLimitUSD
        }

        if wantCloud {
            if let cloudProvider = providers.values.first(where: { !$0.isLocal }) {
                return RoutingDecision(
                    selectedModelId: "cloud-configured-default",
                    selectedTier: .tier4CloudAdvanced,
                    useLocal: false,
                    providerId: cloudProvider.providerId,
                    rationale: "Routed to authorized cloud provider under \(routingMode.rawValue) mode."
                )
            }
            if routingMode == .cloudPreferred {
                throw GlideError.modelUnavailable("No cloud provider configured; refusing silent fallback without explicit local route.")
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
