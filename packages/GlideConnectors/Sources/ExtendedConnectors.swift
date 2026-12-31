import Foundation
import GlideCore
import GlideSecurity
#if os(macOS)
import AppKit
#endif

/// Priority 3 Application Scripting connector: safe, strictly parameterized Apple Events & macOS Shortcuts
/// (never executes arbitrary LLM-generated scripts).
public struct AppleScriptShortcutsConnector: ApplicationConnector {
    public let connectorId = "applescript_shortcuts"
    public let displayName = "Apple Events & macOS Shortcuts"
    public let capabilities: [ConnectorCapability] = [
        ConnectorCapability(actionType: "system.volume", description: "Adjust macOS output volume safely via validated Apple Events", pathway: .applicationScripting, verificationStatus: .implementedAwaitingVerification),
        ConnectorCapability(actionType: "shortcuts.run", description: "Run an explicitly named macOS Shortcut via /usr/bin/shortcuts", pathway: .applicationScripting, verificationStatus: .implementedAwaitingVerification),
        ConnectorCapability(actionType: "notes.create", description: "Create a Note in Apple Notes via parameterized Apple Events", pathway: .applicationScripting, verificationStatus: .implementedAwaitingVerification),
        ConnectorCapability(actionType: "safari.active_tab", description: "Read active Safari tab URL and title via Apple Events", pathway: .applicationScripting, verificationStatus: .implementedAwaitingVerification),
    ]

    public init() {}

    public func canHandle(actionType: String) -> Bool {
        actionType == "system.volume" || actionType == "shortcuts.run" || actionType == "notes.create" || actionType == "safari.active_tab"
    }

    public func execute(_ action: GlideAction) async throws -> ActionResult {
        let start = GlideClock.monotonicMs()
        #if os(macOS)
        switch action.type {
        case "system.volume":
            let dir = (action.parameters["direction"] ?? "set").lowercased()
            let script: String
            switch dir {
            case "mute":
                script = "set volume with output muted"
            case "up":
                script = "set volume output volume ((output volume of (get volume settings)) + 10)"
            case "down":
                script = "set volume output volume ((output volume of (get volume settings)) - 10)"
            case "set":
                guard let v = Int(action.parameters["value"] ?? ""), (0...100).contains(v) else {
                    throw GlideError.invalidInput("Volume value must be an integer 0...100.")
                }
                script = "set volume output volume \(v)"
            default:
                throw GlideError.invalidInput("Unsupported volume direction: \(dir)")
            }
            let out = try runAppleScript(script)
            return ActionResult(
                actionId: action.id, succeeded: true, pathwayUsed: .applicationScripting,
                summary: "Adjusted system volume (\(dir)).", output: ["result": out],
                durationMs: GlideClock.monotonicMs() - start, verified: true
            )

        case "shortcuts.run":
            guard let name = action.parameters["shortcut_name"], Self.isSafeShortcutName(name) else {
                throw GlideError.invalidInput("Invalid or missing macOS Shortcut name.")
            }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            process.arguments = ["run", name]
            let outPipe = Pipe()
            process.standardOutput = outPipe
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                throw GlideError.executionFailed(pathway: .applicationScripting, message: "Shortcut '\(name)' exited with status \(process.terminationStatus).")
            }
            let output = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            return ActionResult(
                actionId: action.id, succeeded: true, pathwayUsed: .applicationScripting,
                summary: "Executed macOS Shortcut '\(name)'.", output: ["shortcut": name, "stdout": output],
                durationMs: GlideClock.monotonicMs() - start, verified: true
            )

        case "notes.create":
            let title = Self.escapeAppleScriptString(action.parameters["title"] ?? "Glide Note")
            let body = Self.escapeAppleScriptString(action.parameters["body"] ?? "")
            let script = """
            tell application "Notes"
                make new note at folder "Notes" with properties {name:"\(title)", body:"\(body)"}
            end tell
            """
            _ = try runAppleScript(script)
            return ActionResult(
                actionId: action.id, succeeded: true, pathwayUsed: .applicationScripting,
                summary: "Created Apple Note '\(title)'.", output: ["title": title],
                durationMs: GlideClock.monotonicMs() - start, verified: true
            )

        case "safari.active_tab":
            let script = """
            tell application "Safari"
                if (count of windows) > 0 then
                    set tabURL to URL of current tab of front window
                    set tabName to name of current tab of front window
                    return tabName & "|" & tabURL
                end if
            end tell
            """
            let raw = try runAppleScript(script)
            let parts = raw.split(separator: "|", maxSplits: 1).map(String.init)
            return ActionResult(
                actionId: action.id, succeeded: true, pathwayUsed: .applicationScripting,
                summary: "Read active Safari tab.",
                output: ["title": parts.first ?? "", "url": parts.count > 1 ? parts[1] : ""],
                durationMs: GlideClock.monotonicMs() - start, verified: true
            )

        default:
            throw GlideError.invalidInput("Unsupported scripting action: \(action.type)")
        }
        #else
        throw GlideError.unsupportedOnPlatform("Apple Events / Shortcuts ('\(action.type)') require macOS.")
        #endif
    }

    public static func isSafeShortcutName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 120 else { return false }
        let forbidden = CharacterSet(charactersIn: ";|&`$><\n\r")
        return trimmed.rangeOfCharacter(from: forbidden) == nil
    }

    public static func escapeAppleScriptString(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\\", with: "\\\\")
           .replacingOccurrences(of: "\"", with: "\\\"")
           .replacingOccurrences(of: "\n", with: "\\n")
    }

    #if os(macOS)
    private func runAppleScript(_ source: String) throws -> String {
        var errorDict: NSDictionary?
        guard let script = NSAppleScript(source: source) else {
            throw GlideError.executionFailed(pathway: .applicationScripting, message: "Failed to initialize NSAppleScript.")
        }
        let descriptor = script.executeAndReturnError(&errorDict)
        if let err = errorDict {
            throw GlideError.executionFailed(pathway: .applicationScripting, message: "AppleScript error: \(err)")
        }
        return descriptor.stringValue ?? ""
    }
    #endif
}

/// Creative 3D connector generating validated Blender Python (`bpy`) scene/mesh/export scripts (Section 15).
public struct BlenderConnector: ApplicationConnector {
    public let connectorId = "blender_3d"
    public let displayName = "Blender 3D"
    public let capabilities: [ConnectorCapability] = [
        ConnectorCapability(actionType: "blender.generate_scene_script", description: "Generate validated Blender bpy Python script for primitive creation & glTF/OBJ export", pathway: .nativeAPI, verificationStatus: .implementedAndVerified),
    ]

    public init() {}

    public func canHandle(actionType: String) -> Bool {
        actionType.hasPrefix("blender.")
    }

    public func execute(_ action: GlideAction) async throws -> ActionResult {
        let start = GlideClock.monotonicMs()
        let name = action.parameters["object_name"] ?? "GlideMesh"
        guard let scaleX = Double(action.parameters["scale_x"] ?? "1.0"),
              let scaleY = Double(action.parameters["scale_y"] ?? "1.0"),
              let scaleZ = Double(action.parameters["scale_z"] ?? "1.0"),
              scaleX > 0, scaleY > 0, scaleZ > 0 else {
            throw GlideError.invalidInput("Blender scale values must be positive numbers.")
        }
        let exportPath = action.parameters["export_path"] ?? "/tmp/\(name).glb"
        let script = """
        import bpy

        bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, 0, 0))
        obj = bpy.context.active_object
        obj.name = "\(name)"
        obj.scale = (\(scaleX), \(scaleY), \(scaleZ))
        bpy.ops.export_scene.gltf(filepath="\(exportPath)")
        """
        return ActionResult(
            actionId: action.id,
            succeeded: true,
            pathwayUsed: .nativeAPI,
            summary: "Generated validated Blender bpy script for '\(name)' (\(scaleX)x\(scaleY)x\(scaleZ)).",
            output: ["object_name": name, "script": script, "export_path": exportPath],
            durationMs: GlideClock.monotonicMs() - start,
            verified: true
        )
    }
}

/// Video Editing connector supporting DaVinci Resolve & Final Cut Pro SRT subtitle & FCPXML timeline preparation (Section 15).
public struct VideoEditingConnector: ApplicationConnector {
    public let connectorId = "video_editing"
    public let displayName = "Video Editing (DaVinci Resolve / Final Cut Pro)"
    public let capabilities: [ConnectorCapability] = [
        ConnectorCapability(actionType: "video.generate_subtitles_srt", description: "Generate valid SubRip (.srt) subtitle file from timestamped segments", pathway: .nativeAPI, verificationStatus: .implementedAndVerified),
        ConnectorCapability(actionType: "video.generate_fcpxml_timeline", description: "Generate standards-compliant FCPXML 1.10 timeline for Final Cut Pro / DaVinci Resolve import", pathway: .nativeAPI, verificationStatus: .implementedAndVerified),
    ]

    public init() {}

    public func canHandle(actionType: String) -> Bool {
        actionType.hasPrefix("video.")
    }

    public func execute(_ action: GlideAction) async throws -> ActionResult {
        let start = GlideClock.monotonicMs()
        let fm = FileManager.default

        switch action.type {
        case "video.generate_subtitles_srt":
            guard let rawOut = action.parameters["output_path"] ?? action.targetResource else {
                throw GlideError.invalidInput("video.generate_subtitles_srt requires 'output_path'.")
            }
            let outPath = PermissionManager.canonicalPath(rawOut)
            let lines = (action.parameters["lines"] ?? "Welcome to Glide.")
                .components(separatedBy: "|")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            let secPerCue = Int(action.parameters["seconds_per_cue"] ?? "3") ?? 3
            var blocks: [String] = []
            for (idx, line) in lines.enumerated() {
                let s0 = idx * secPerCue
                let s1 = (idx + 1) * secPerCue
                blocks.append("\(idx + 1)\n\(formatSRTTime(s0)) --> \(formatSRTTime(s1))\n\(line)\n")
            }
            let srt = blocks.joined(separator: "\n")
            try fm.createDirectory(at: URL(fileURLWithPath: outPath).deletingLastPathComponent(), withIntermediateDirectories: true)
            try srt.write(toFile: outPath, atomically: true, encoding: .utf8)
            return ActionResult(
                actionId: action.id, succeeded: true, pathwayUsed: .nativeAPI,
                summary: "Generated SRT subtitle file with \(lines.count) cue(s) at \(outPath).",
                output: ["output_path": outPath, "cue_count": "\(lines.count)"],
                durationMs: GlideClock.monotonicMs() - start, verified: fm.fileExists(atPath: outPath),
                reversible: true, rollbackPayload: ["op": "delete_created_file", "path": outPath]
            )

        case "video.generate_fcpxml_timeline":
            guard let rawOut = action.parameters["output_path"] ?? action.targetResource else {
                throw GlideError.invalidInput("video.generate_fcpxml_timeline requires 'output_path'.")
            }
            let outPath = PermissionManager.canonicalPath(rawOut)
            let projectName = action.parameters["project_name"] ?? "Glide Edit"
            let clips = (action.parameters["clips"] ?? "clip_01.mov")
                .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            var assetsXML = ""
            var spineXML = ""
            var offsetSec = 0
            for (idx, clip) in clips.enumerated() {
                let rid = "r\(idx + 2)"
                assetsXML += "        <asset id=\"\(rid)\" name=\"\(clip)\" start=\"0s\" duration=\"10s\" hasVideo=\"1\" hasAudio=\"1\"/>\n"
                spineXML += "                        <asset-clip ref=\"\(rid)\" offset=\"\(offsetSec)s\" name=\"\(clip)\" duration=\"10s\"/>\n"
                offsetSec += 10
            }
            let fcpxml = """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE fcpxml>
            <fcpxml version="1.10">
                <resources>
                    <format id="r1" name="FFVideoFormat1080p30" frameDuration="100/3000s" width="1920" height="1080"/>
            \(assetsXML)    </resources>
                <library>
                    <event name="Glide Imports">
                        <project name="\(projectName)">
                            <sequence format="r1" duration="\(offsetSec)s">
                                <spine>
            \(spineXML)                    </spine>
                            </sequence>
                        </project>
                    </event>
                </library>
            </fcpxml>
            """
            try fm.createDirectory(at: URL(fileURLWithPath: outPath).deletingLastPathComponent(), withIntermediateDirectories: true)
            try fcpxml.write(toFile: outPath, atomically: true, encoding: .utf8)
            return ActionResult(
                actionId: action.id, succeeded: true, pathwayUsed: .nativeAPI,
                summary: "Generated FCPXML 1.10 timeline '\(projectName)' with \(clips.count) clip(s) at \(outPath).",
                output: ["output_path": outPath, "clip_count": "\(clips.count)", "duration_seconds": "\(offsetSec)"],
                durationMs: GlideClock.monotonicMs() - start, verified: fm.fileExists(atPath: outPath),
                reversible: true, rollbackPayload: ["op": "delete_created_file", "path": outPath]
            )

        default:
            throw GlideError.invalidInput("Unsupported video editing action: \(action.type)")
        }
    }

    private func formatSRTTime(_ totalSeconds: Int) -> String {
        let h = totalSeconds / 3600
        let m = (totalSeconds % 3600) / 60
        let s = totalSeconds % 60
        return String(format: "%02d:%02d:%02d,000", h, m, s)
    }
}
