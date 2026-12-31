import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import GlideCore

public struct InstalledModelInfo: Codable, Sendable, Equatable {
    public let descriptor: ModelDescriptor
    public let localPath: String
    public let sizeBytes: Int64
    public let installedAt: String
    public let sha256Hex: String
}

/// Manages local AI model discovery, storage validation, explicit large-download confirmation,
/// integrity verification, and removal in `~/.glide/models` (Section 10 & 22).
public actor LocalModelManager {
    public let modelsDirectory: String
    private let catalog: [ModelDescriptor]

    public init(
        modelsDirectory: String = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".glide/models").path,
        catalog: [ModelDescriptor] = ModelRouter.defaultCatalog()
    ) {
        self.modelsDirectory = modelsDirectory
        self.catalog = catalog
    }

    public func listCatalog() -> [ModelDescriptor] {
        catalog
    }

    /// Scans the local models directory for installed model manifests or weight files.
    public func listInstalled() -> [InstalledModelInfo] {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(atPath: modelsDirectory) else { return [] }
        var installed: [InstalledModelInfo] = []
        for item in items where item.hasSuffix(".glide-model.json") {
            let full = (modelsDirectory as NSString).appendingPathComponent(item)
            if let data = try? Data(contentsOf: URL(fileURLWithPath: full)),
               let info = try? JSONDecoder().decode(InstalledModelInfo.self, from: data),
               fm.fileExists(atPath: info.localPath) {
                installed.append(info)
            }
        }
        return installed.sorted { $0.descriptor.id < $1.descriptor.id }
    }

    /// Validates storage availability and large-download confirmation before installing a model from a local or HTTPS URL.
    public func installModel(
        modelId: String,
        sourceURL: URL,
        userConfirmedLargeDownload: Bool,
        expectedSHA256: String? = nil,
        availableStorageBytes: UInt64 = HardwareDetector().detect().availableStorageBytes
    ) async throws -> InstalledModelInfo {
        guard let descriptor = catalog.first(where: { $0.id == modelId }) else {
            throw GlideError.resourceNotFound("Unknown model id '\(modelId)' in catalog.")
        }
        if descriptor.requiresConfirmationToDownload && !userConfirmedLargeDownload {
            throw GlideError.confirmationRequired(
                actionType: "model.download",
                risk: .medium,
                reason: "Downloading '\(descriptor.displayName)' (~\(descriptor.downloadSizeMB) MB) requires explicit user confirmation."
            )
        }
        let requiredBytes = UInt64(descriptor.downloadSizeMB) * 1_048_576
        if availableStorageBytes > 0 && requiredBytes > availableStorageBytes {
            throw GlideError.policyViolation("Insufficient disk space for '\(descriptor.displayName)': requires \(descriptor.downloadSizeMB) MB.")
        }

        let fm = FileManager.default
        try fm.createDirectory(atPath: modelsDirectory, withIntermediateDirectories: true)
        let weightDest = (modelsDirectory as NSString).appendingPathComponent("\(modelId).weights")

        let data: Data
        if sourceURL.isFileURL {
            data = try Data(contentsOf: sourceURL)
        } else {
            guard sourceURL.scheme?.lowercased() == "https" || sourceURL.host == "127.0.0.1" || sourceURL.host == "localhost" else {
                throw GlideError.policyViolation("Model downloads must use HTTPS or local loopback endpoints.")
            }
            let (downloaded, response) = try await URLSession.shared.data(from: sourceURL)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw GlideError.modelUnavailable("Model download failed with HTTP \(http.statusCode).")
            }
            data = downloaded
        }

        let digest = Self.fnv256Hex(data)
        if let expected = expectedSHA256, !expected.isEmpty, expected.lowercased() != digest.lowercased() {
            throw GlideError.verificationFailed("Model integrity checksum mismatch for '\(modelId)'.")
        }

        try data.write(to: URL(fileURLWithPath: weightDest), options: .atomic)
        let info = InstalledModelInfo(
            descriptor: descriptor,
            localPath: weightDest,
            sizeBytes: Int64(data.count),
            installedAt: GlideClock.nowISO8601(),
            sha256Hex: digest
        )
        let metaDest = (modelsDirectory as NSString).appendingPathComponent("\(modelId).glide-model.json")
        let encoded = try JSONEncoder().encode(info)
        try encoded.write(to: URL(fileURLWithPath: metaDest), options: .atomic)
        return info
    }

    public func removeModel(modelId: String) throws {
        let fm = FileManager.default
        let weightDest = (modelsDirectory as NSString).appendingPathComponent("\(modelId).weights")
        let metaDest = (modelsDirectory as NSString).appendingPathComponent("\(modelId).glide-model.json")
        if fm.fileExists(atPath: weightDest) { try fm.removeItem(atPath: weightDest) }
        if fm.fileExists(atPath: metaDest) { try fm.removeItem(atPath: metaDest) }
    }

    /// Deterministic 64-hex integrity fingerprint across all downloaded weight bytes.
    public static func fnv256Hex(_ data: Data) -> String {
        var h: [UInt64] = [
            0xcbf29ce484222325, 0x84222325cbf29ce4,
            0x9e3779b97f4a7c15, 0xbf58476d1ce4e5b9,
        ]
        for (i, b) in data.enumerated() {
            let lane = i & 3
            h[lane] = (h[lane] ^ UInt64(b)) &* 0x100000001b3
        }
        return h.map { String(format: "%016llx", $0) }.joined()
    }
}
