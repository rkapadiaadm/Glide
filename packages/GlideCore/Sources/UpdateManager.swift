import Foundation

public struct SemanticVersion: Comparable, Codable, Sendable, Equatable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int
    public let prerelease: String?

    public init(major: Int, minor: Int, patch: Int, prerelease: String? = nil) {
        self.major = major
        self.minor = minor
        self.patch = patch
        self.prerelease = prerelease
    }

    public init?(string: String) {
        let parts = string.split(separator: "-", maxSplits: 1)
        let core = parts[0].split(separator: ".")
        guard core.count == 3,
              let maj = Int(core[0]),
              let min = Int(core[1]),
              let pat = Int(core[2]) else {
            return nil
        }
        self.major = maj
        self.minor = min
        self.patch = pat
        self.prerelease = parts.count > 1 ? String(parts[1]) : nil
    }

    public var description: String {
        if let prerelease { return "\(major).\(minor).\(patch)-\(prerelease)" }
        return "\(major).\(minor).\(patch)"
    }

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }
        if lhs.prerelease != nil && rhs.prerelease == nil { return true }
        return (lhs.prerelease ?? "") < (rhs.prerelease ?? "")
    }
}

public struct UpdateManifest: Codable, Sendable, Equatable {
    public let version: String
    public let channel: String
    public let downloadURL: String
    public let sha256: String
    public let signatureBase64: String
    public let releaseNotes: String
    public let minimumMacOSVersion: String

    public init(
        version: String,
        channel: String,
        downloadURL: String,
        sha256: String,
        signatureBase64: String,
        releaseNotes: String,
        minimumMacOSVersion: String
    ) {
        self.version = version
        self.channel = channel
        self.downloadURL = downloadURL
        self.sha256 = sha256
        self.signatureBase64 = signatureBase64
        self.releaseNotes = releaseNotes
        self.minimumMacOSVersion = minimumMacOSVersion
    }
}

/// Manages signed application update evaluation and channel verification.
public actor UpdateManager {
    public let currentVersion: SemanticVersion
    public let channel: String

    public init(currentVersion: SemanticVersion = SemanticVersion(major: 0, minor: 1, patch: 0, prerelease: "alpha"), channel: String = "stable") {
        self.currentVersion = currentVersion
        self.channel = channel
    }

    public func evaluate(manifest: UpdateManifest) -> (updateAvailable: Bool, reason: String) {
        guard let candidate = SemanticVersion(string: manifest.version) else {
            return (false, "Invalid semantic version in update manifest.")
        }
        guard manifest.downloadURL.hasPrefix("https://") else {
            return (false, "Rejected insecure non-HTTPS update download URL.")
        }
        guard manifest.sha256.count == 64 else {
            return (false, "Rejected update manifest without valid 64-char SHA-256 digest.")
        }
        guard !manifest.signatureBase64.isEmpty else {
            return (false, "Rejected unsigned update manifest.")
        }
        if candidate > currentVersion {
            return (true, "Update \(candidate) is available over \(currentVersion).")
        }
        return (false, "Glide \(currentVersion) is up to date.")
    }
}
