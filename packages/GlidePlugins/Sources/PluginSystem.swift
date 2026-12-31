import Foundation
import GlideCore
import GlideSecurity

/// Plugin manifest declaring strict capabilities, schemas, network, storage, and OS support (Section 21).
public struct PluginManifest: Codable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let version: String
    public let developer: String
    public let description: String
    public let requiredPermissions: [String]
    public let supportedActions: [String]
    public let inputSchemas: [String: String]
    public let outputSchemas: [String: String]
    public let networkRequirements: [String]
    public let storageRequirements: [String]
    public let supportedOperatingSystems: [String]
    public let executableCommand: [String]

    public init(
        id: String,
        name: String,
        version: String,
        developer: String,
        description: String,
        requiredPermissions: [String],
        supportedActions: [String],
        inputSchemas: [String: String] = [:],
        outputSchemas: [String: String] = [:],
        networkRequirements: [String] = [],
        storageRequirements: [String] = [],
        supportedOperatingSystems: [String] = ["macos", "linux"],
        executableCommand: [String]
    ) {
        self.id = id
        self.name = name
        self.version = version
        self.developer = developer
        self.description = description
        self.requiredPermissions = requiredPermissions
        self.supportedActions = supportedActions
        self.inputSchemas = inputSchemas
        self.outputSchemas = outputSchemas
        self.networkRequirements = networkRequirements
        self.storageRequirements = storageRequirements
        self.supportedOperatingSystems = supportedOperatingSystems
        self.executableCommand = executableCommand
    }
}

public struct InstalledPlugin: Codable, Sendable, Equatable {
    public let manifest: PluginManifest
    public let installPath: String
    public var isEnabled: Bool
    public var approvedPermissions: Set<String>
}

public struct PluginInvocationRequest: Codable, Sendable {
    public let action: String
    public let parameters: [String: String]
}

public struct PluginInvocationResponse: Codable, Sendable {
    public let ok: Bool
    public let output: [String: String]
    public let error: String?
}

/// Manages plugin installation (default disabled until reviewed), permission grants, and isolated subprocess execution.
public actor PluginManager {
    private var plugins: [String: InstalledPlugin] = [:]
    private let permissionManager: PermissionManager

    public init(permissionManager: PermissionManager) {
        self.permissionManager = permissionManager
    }

    /// Installs a plugin in DISABLED state by default — never grants unrestricted access automatically (Section 21).
    public func install(manifest: PluginManifest, installPath: String) throws -> InstalledPlugin {
        guard !manifest.id.isEmpty, !manifest.executableCommand.isEmpty else {
            throw GlideError.pluginError("Plugin manifest must declare a valid id and executable command.")
        }
        let installed = InstalledPlugin(
            manifest: manifest,
            installPath: installPath,
            isEnabled: false,
            approvedPermissions: []
        )
        plugins[manifest.id] = installed
        return installed
    }

    public func approvePermissionsAndEnable(pluginId: String, approvedPermissions: Set<String>) async throws {
        guard var plugin = plugins[pluginId] else {
            throw GlideError.resourceNotFound("Plugin '\(pluginId)' not installed.")
        }
        let required = Set(plugin.manifest.requiredPermissions)
        guard required.isSubset(of: approvedPermissions) else {
            let missing = required.subtracting(approvedPermissions).sorted().joined(separator: ", ")
            throw GlideError.permissionDenied(
                scope: pluginId,
                capability: missing,
                reason: "Cannot enable plugin until user approves required permissions: \(missing)."
            )
        }
        for cap in approvedPermissions {
            await permissionManager.grant(PermissionGrant(
                scopeType: .plugin,
                scopeIdentifier: pluginId,
                capability: cap,
                decision: .allow
            ))
        }
        plugin.approvedPermissions = approvedPermissions
        plugin.isEnabled = true
        plugins[pluginId] = plugin
    }

    public func disable(pluginId: String) {
        plugins[pluginId]?.isEnabled = false
    }

    public func remove(pluginId: String) async {
        plugins.removeValue(forKey: pluginId)
        await permissionManager.revoke(scopeType: .plugin, scopeIdentifier: pluginId)
    }

    public func listPlugins() -> [InstalledPlugin] {
        Array(plugins.values).sorted { $0.manifest.name < $1.manifest.name }
    }

    /// Runs a plugin action in an isolated subprocess with stripped environment (zero leaked credentials)
    /// and strict timeout enforcement.
    public func invoke(pluginId: String, action: String, parameters: [String: String], timeoutMs: Int = 10_000) async throws -> PluginInvocationResponse {
        guard let plugin = plugins[pluginId] else {
            throw GlideError.resourceNotFound("Plugin '\(pluginId)' is not installed.")
        }
        guard plugin.isEnabled else {
            throw GlideError.permissionDenied(scope: pluginId, capability: action, reason: "Plugin '\(pluginId)' is disabled.")
        }
        guard plugin.manifest.supportedActions.contains(action) else {
            throw GlideError.pluginError("Plugin '\(pluginId)' does not declare action '\(action)'.")
        }
        for perm in plugin.manifest.requiredPermissions {
            let decision = await permissionManager.decision(scopeType: .plugin, scopeIdentifier: pluginId, capability: perm)
            if decision != .allow {
                throw GlideError.permissionDenied(scope: pluginId, capability: perm, reason: "Plugin permission '\(perm)' was revoked or denied.")
            }
        }

        let cmd = plugin.manifest.executableCommand
        let process = Process()
        process.executableURL = URL(fileURLWithPath: cmd[0])
        process.arguments = Array(cmd.dropFirst())
        process.currentDirectoryURL = URL(fileURLWithPath: plugin.installPath)
        // Strict isolated environment: pass only minimal PATH and locale, never user secrets/tokens
        process.environment = [
            "PATH": "/usr/local/bin:/usr/bin:/bin:/opt/pyenv/shims:/opt/nvm/current/bin",
            "GLIDE_PLUGIN_ID": pluginId,
            "GLIDE_SANDBOX": "1",
        ]

        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let reqData = try JSONEncoder().encode(PluginInvocationRequest(action: action, parameters: parameters))
        try process.run()
        stdinPipe.fileHandleForWriting.write(reqData)
        stdinPipe.fileHandleForWriting.write(Data("\n".utf8))
        try stdinPipe.fileHandleForWriting.close()

        let deadline = GlideClock.monotonicMs() + Double(timeoutMs)
        while process.isRunning {
            if GlideClock.monotonicMs() > deadline {
                process.terminate()
                throw GlideError.timeout(operation: "plugin:\(pluginId):\(action)", budgetMs: timeoutMs)
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }

        let outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        guard process.terminationStatus == 0 else {
            let errText = String(data: errData, encoding: .utf8) ?? "Exit code \(process.terminationStatus)"
            throw GlideError.pluginError("Plugin '\(pluginId)' exited with status \(process.terminationStatus): \(errText)")
        }
        return try JSONDecoder().decode(PluginInvocationResponse.self, from: outData)
    }
}
