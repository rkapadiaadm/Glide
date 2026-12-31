import Foundation
#if os(macOS)
import IOKit.ps
#endif

public enum MemoryTier: String, Codable, Sendable {
    case under16GB = "under_16gb"
    case tier16GB = "16gb"
    case tier24GB = "24gb"
    case tier32GBPlus = "32gb_plus"

    public static func classify(totalRAMBytes: UInt64) -> MemoryTier {
        let gb = Double(totalRAMBytes) / 1_073_741_824.0
        if gb >= 30.0 { return .tier32GBPlus }
        if gb >= 22.0 { return .tier24GB }
        if gb >= 14.0 { return .tier16GB }
        return .under16GB
    }
}

public enum ThermalLevel: String, Codable, Sendable {
    case nominal
    case fair
    case serious
    case critical
}

public struct BatteryStatus: Codable, Sendable, Equatable {
    public let hasBattery: Bool
    public let isCharging: Bool
    public let percentage: Int?

    public init(hasBattery: Bool, isCharging: Bool, percentage: Int?) {
        self.hasBattery = hasBattery
        self.isCharging = isCharging
        self.percentage = percentage
    }
}

public struct HardwareProfile: Codable, Sendable, Equatable {
    public let osName: String
    public let osVersion: String
    public let architecture: String
    public let isAppleSilicon: Bool
    public let cpuBrand: String
    public let logicalCPUs: Int
    public let totalRAMBytes: UInt64
    public let availableRAMBytes: UInt64
    public let memoryTier: MemoryTier
    public let availableStorageBytes: UInt64
    public let gpuDescription: String
    public let supportsMetal: Bool
    public let battery: BatteryStatus
    public let thermalState: ThermalLevel
    public let installedTools: [String: Bool]
    public let supportedInferenceFrameworks: [String]
    public let detectedLocalModels: [String]

    public var totalRAMGB: Double {
        Double(totalRAMBytes) / 1_073_741_824.0
    }

    public var availableStorageGB: Double {
        Double(availableStorageBytes) / 1_073_741_824.0
    }

    public init(
        osName: String,
        osVersion: String,
        architecture: String,
        isAppleSilicon: Bool,
        cpuBrand: String,
        logicalCPUs: Int,
        totalRAMBytes: UInt64,
        availableRAMBytes: UInt64,
        memoryTier: MemoryTier,
        availableStorageBytes: UInt64,
        gpuDescription: String,
        supportsMetal: Bool,
        battery: BatteryStatus,
        thermalState: ThermalLevel,
        installedTools: [String: Bool],
        supportedInferenceFrameworks: [String],
        detectedLocalModels: [String]
    ) {
        self.osName = osName
        self.osVersion = osVersion
        self.architecture = architecture
        self.isAppleSilicon = isAppleSilicon
        self.cpuBrand = cpuBrand
        self.logicalCPUs = logicalCPUs
        self.totalRAMBytes = totalRAMBytes
        self.availableRAMBytes = availableRAMBytes
        self.memoryTier = memoryTier
        self.availableStorageBytes = availableStorageBytes
        self.gpuDescription = gpuDescription
        self.supportsMetal = supportsMetal
        self.battery = battery
        self.thermalState = thermalState
        self.installedTools = installedTools
        self.supportedInferenceFrameworks = supportedInferenceFrameworks
        self.detectedLocalModels = detectedLocalModels
    }
}

public struct HardwareDetector: Sendable {
    public init() {}

    public func detect() -> HardwareProfile {
        let info = ProcessInfo.processInfo
        let totalRAM = info.physicalMemory
        let availableRAM = detectAvailableMemoryBytes(fallbackTotal: totalRAM)
        let storage = detectAvailableStorageBytes()
        let tools = detectInstalledTools()
        let arch = detectArchitecture()
        let cpuBrand = detectCPUBrand()
        #if os(macOS)
        let osName = "macOS"
        let isAppleSilicon = arch.contains("arm64")
        let supportsMetal = true
        let gpuDesc = isAppleSilicon ? "Apple Silicon Unified GPU (Metal)" : "macOS Metal GPU"
        let battery = detectMacBattery()
        let thermal = mapThermalState(info.thermalState)
        var frameworks = ["CoreML", "Accelerate"]
        if isAppleSilicon { frameworks.insert("MLX", at: 0) }
        if tools["llama-server"] == true || tools["llama-cli"] == true { frameworks.append("llama.cpp") }
        if tools["ollama"] == true { frameworks.append("Ollama") }
        if tools["whisper-cli"] == true { frameworks.append("whisper.cpp") }
        #else
        let osName = "Linux"
        let isAppleSilicon = false
        let supportsMetal = false
        let gpuDesc = "CPU / No Metal GPU (Linux Host)"
        let battery = detectLinuxBattery()
        let thermal = ThermalLevel.nominal
        var frameworks = ["OpenAI-Compatible HTTP"]
        if tools["llama-server"] == true || tools["llama-cli"] == true { frameworks.append("llama.cpp") }
        if tools["ollama"] == true { frameworks.append("Ollama") }
        if tools["whisper-cli"] == true { frameworks.append("whisper.cpp") }
        #endif

        let localModels = scanLocalModelsDirectory()

        return HardwareProfile(
            osName: osName,
            osVersion: info.operatingSystemVersionString,
            architecture: arch,
            isAppleSilicon: isAppleSilicon,
            cpuBrand: cpuBrand,
            logicalCPUs: info.processorCount,
            totalRAMBytes: totalRAM,
            availableRAMBytes: availableRAM,
            memoryTier: MemoryTier.classify(totalRAMBytes: totalRAM),
            availableStorageBytes: storage,
            gpuDescription: gpuDesc,
            supportsMetal: supportsMetal,
            battery: battery,
            thermalState: thermal,
            installedTools: tools,
            supportedInferenceFrameworks: frameworks,
            detectedLocalModels: localModels
        )
    }

    private func detectArchitecture() -> String {
        #if arch(arm64)
        return "arm64"
        #elseif arch(x86_64)
        return "x86_64"
        #else
        return "unknown"
        #endif
    }

    private func detectCPUBrand() -> String {
        #if os(macOS)
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        if size > 0 {
            var buffer = [CChar](repeating: 0, count: size)
            if sysctlbyname("machdep.cpu.brand_string", &buffer, &size, nil, 0) == 0 {
                let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
                return String(decoding: bytes, as: UTF8.self)
            }
        }
        return "Apple Silicon"
        #else
        if let text = try? String(contentsOfFile: "/proc/cpuinfo", encoding: .utf8) {
            for line in text.split(separator: "\n") {
                if line.lowercased().hasPrefix("model name") {
                    let parts = line.split(separator: ":", maxSplits: 1)
                    if parts.count == 2 {
                        return parts[1].trimmingCharacters(in: .whitespaces)
                    }
                }
            }
        }
        return "Unknown CPU"
        #endif
    }

    private func detectAvailableMemoryBytes(fallbackTotal: UInt64) -> UInt64 {
        #if os(Linux)
        if let text = try? String(contentsOfFile: "/proc/meminfo", encoding: .utf8) {
            for line in text.split(separator: "\n") {
                if line.hasPrefix("MemAvailable:") {
                    let tokens = line.split(whereSeparator: { $0.isWhitespace })
                    if tokens.count >= 2, let kb = UInt64(tokens[1]) {
                        return kb * 1024
                    }
                }
            }
        }
        #endif
        return fallbackTotal / 2
    }

    private func detectAvailableStorageBytes() -> UInt64 {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if let attrs = try? FileManager.default.attributesOfFileSystem(forPath: home),
           let free = attrs[.systemFreeSize] as? NSNumber {
            return free.uint64Value
        }
        return 0
    }

    private func detectInstalledTools() -> [String: Bool] {
        let candidates = ["swift", "rustc", "cargo", "node", "python3", "sqlite3", "ollama", "llama-server", "whisper-cli", "git"]
        let pathEnv = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/local/bin:/usr/bin:/bin"
        var searchDirs = pathEnv.split(separator: ":").map(String.init)
        let swiftlyBin = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".local/share/swiftly/toolchains/6.4.4/usr/bin").path
        searchDirs.append(swiftlyBin)

        var result: [String: Bool] = [:]
        for tool in candidates {
            let found = searchDirs.contains { dir in
                let full = (dir as NSString).appendingPathComponent(tool)
                return FileManager.default.isExecutableFile(atPath: full)
            }
            result[tool] = found
        }
        return result
    }

    private func scanLocalModelsDirectory() -> [String] {
        let glideModels = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".glide/models")
        guard let items = try? FileManager.default.contentsOfDirectory(atPath: glideModels.path) else {
            return []
        }
        return items.filter { !$0.hasPrefix(".") }.sorted()
    }

    #if os(macOS)
    private func mapThermalState(_ state: ProcessInfo.ThermalState) -> ThermalLevel {
        switch state {
        case .nominal: return .nominal
        case .fair: return .fair
        case .serious: return .serious
        case .critical: return .critical
        @unknown default: return .nominal
        }
    }

    private func detectMacBattery() -> BatteryStatus {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef],
              let first = sources.first,
              let desc = IOPSGetPowerSourceDescription(snapshot, first)?.takeUnretainedValue() as? [String: Any] else {
            return BatteryStatus(hasBattery: false, isCharging: true, percentage: nil)
        }
        let current = desc[kIOPSCurrentCapacityKey as String] as? Int ?? 100
        let maxCap = desc[kIOPSMaxCapacityKey as String] as? Int ?? 100
        let pct = maxCap > 0 ? Int((Double(current) / Double(maxCap)) * 100.0) : nil
        let isCharging = (desc[kIOPSIsChargingKey as String] as? Bool) ?? false
        return BatteryStatus(hasBattery: true, isCharging: isCharging, percentage: pct)
    }
    #else
    private func detectLinuxBattery() -> BatteryStatus {
        let base = "/sys/class/power_supply/BAT0"
        guard FileManager.default.fileExists(atPath: base) else {
            return BatteryStatus(hasBattery: false, isCharging: true, percentage: nil)
        }
        let capStr = (try? String(contentsOfFile: "\(base)/capacity", encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        let statusStr = (try? String(contentsOfFile: "\(base)/status", encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        return BatteryStatus(
            hasBattery: true,
            isCharging: statusStr == "Charging" || statusStr == "Full",
            percentage: capStr.flatMap(Int.init)
        )
    }
    #endif
}
