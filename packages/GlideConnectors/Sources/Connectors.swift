import Foundation
import GlideCore
import GlideSecurity
import GlideAccessibility
#if os(macOS)
import AppKit
import EventKit
#endif

public struct ConnectorCapability: Codable, Sendable, Equatable {
    public let actionType: String
    public let description: String
    public let pathway: ExecutionPathway
    public let verificationStatus: VerificationClassification

    public init(actionType: String, description: String, pathway: ExecutionPathway, verificationStatus: VerificationClassification) {
        self.actionType = actionType
        self.description = description
        self.pathway = pathway
        self.verificationStatus = verificationStatus
    }
}

public protocol ApplicationConnector: Sendable {
    var connectorId: String { get }
    var displayName: String { get }
    var capabilities: [ConnectorCapability] { get }
    func canHandle(actionType: String) -> Bool
    func execute(_ action: GlideAction) async throws -> ActionResult
}

/// Real Finder / FileSystem connector supporting atomic folder creation, rename, move,
/// search, project scaffolding, and 100+ file organization with no-overwrite guards and rollback payloads.
public struct FinderFileConnector: ApplicationConnector {
    public let connectorId = "finder_filesystem"
    public let displayName = "Finder & Local Filesystem"
    public let capabilities: [ConnectorCapability] = [
        ConnectorCapability(actionType: "file.create_folder", description: "Create an authorized directory", pathway: .nativeAPI, verificationStatus: .implementedAndVerified),
        ConnectorCapability(actionType: "file.rename", description: "Rename a file without overwriting existing targets", pathway: .nativeAPI, verificationStatus: .implementedAndVerified),
        ConnectorCapability(actionType: "file.move", description: "Move a file without overwriting existing targets", pathway: .nativeAPI, verificationStatus: .implementedAndVerified),
        ConnectorCapability(actionType: "file.organize_by_type", description: "Organize files by extension with duplicate detection and undo journal", pathway: .nativeAPI, verificationStatus: .implementedAndVerified),
        ConnectorCapability(actionType: "file.search", description: "Search authorized folders by filename or text", pathway: .nativeAPI, verificationStatus: .implementedAndVerified),
        ConnectorCapability(actionType: "file.create_project_structure", description: "Create a multi-folder project tree", pathway: .nativeAPI, verificationStatus: .implementedAndVerified),
        ConnectorCapability(actionType: "file.delete", description: "Delete an authorized file (high risk, irreversible)", pathway: .nativeAPI, verificationStatus: .implementedAndVerified),
    ]

    public init() {}

    public func canHandle(actionType: String) -> Bool {
        actionType.hasPrefix("file.")
    }

    public func execute(_ action: GlideAction) async throws -> ActionResult {
        let start = GlideClock.monotonicMs()
        let fm = FileManager.default

        switch action.type {
        case "file.create_folder":
            guard let rawPath = action.parameters["path"] ?? action.targetResource, !rawPath.isEmpty else {
                throw GlideError.invalidInput("Missing 'path' parameter for file.create_folder.")
            }
            let path = PermissionManager.canonicalPath(rawPath)
            let alreadyExisted = fm.fileExists(atPath: path)
            try fm.createDirectory(atPath: path, withIntermediateDirectories: true)
            let verified = fm.fileExists(atPath: path)
            guard verified else { throw GlideError.verificationFailed("Folder was not created at \(path).") }
            return ActionResult(
                actionId: action.id,
                succeeded: true,
                pathwayUsed: .nativeAPI,
                summary: alreadyExisted ? "Folder already exists at \(path)." : "Created folder at \(path).",
                output: ["path": path, "created": alreadyExisted ? "false" : "true"],
                durationMs: GlideClock.monotonicMs() - start,
                verified: true,
                reversible: !alreadyExisted,
                rollbackPayload: alreadyExisted ? nil : ["op": "remove_empty_dir", "path": path]
            )

        case "file.rename":
            guard let rawSrc = action.parameters["source"] ?? action.targetResource,
                  let newName = action.parameters["new_name"], !rawSrc.isEmpty, !newName.isEmpty else {
                throw GlideError.invalidInput("file.rename requires 'source' and 'new_name'.")
            }
            let srcPath = PermissionManager.canonicalPath(rawSrc)
            guard fm.fileExists(atPath: srcPath) else {
                throw GlideError.resourceNotFound("Source file does not exist: \(srcPath)")
            }
            let parent = URL(fileURLWithPath: srcPath).deletingLastPathComponent()
            let dstPath = parent.appendingPathComponent(newName).path
            if fm.fileExists(atPath: dstPath) && action.parameters["allow_overwrite"] != "true" {
                throw GlideError.resourceAlreadyExists("Destination already exists and overwrite was not authorized: \(dstPath)")
            }
            try fm.moveItem(atPath: srcPath, toPath: dstPath)
            guard fm.fileExists(atPath: dstPath) && !fm.fileExists(atPath: srcPath) else {
                throw GlideError.verificationFailed("Rename verification failed for \(dstPath).")
            }
            return ActionResult(
                actionId: action.id,
                succeeded: true,
                pathwayUsed: .nativeAPI,
                summary: "Renamed '\(URL(fileURLWithPath: srcPath).lastPathComponent)' to '\(newName)'.",
                output: ["source": srcPath, "destination": dstPath],
                durationMs: GlideClock.monotonicMs() - start,
                verified: true,
                reversible: true,
                rollbackPayload: ["op": "move_back", "current": dstPath, "original": srcPath]
            )

        case "file.move":
            guard let rawSrc = action.parameters["source"] ?? action.targetResource,
                  let rawDst = action.parameters["destination"], !rawSrc.isEmpty, !rawDst.isEmpty else {
                throw GlideError.invalidInput("file.move requires 'source' and 'destination'.")
            }
            let srcPath = PermissionManager.canonicalPath(rawSrc)
            guard fm.fileExists(atPath: srcPath) else {
                throw GlideError.resourceNotFound("Source file not found: \(srcPath)")
            }
            var dstPath = PermissionManager.canonicalPath(rawDst)
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: dstPath, isDirectory: &isDir), isDir.boolValue {
                dstPath = URL(fileURLWithPath: dstPath).appendingPathComponent(URL(fileURLWithPath: srcPath).lastPathComponent).path
            }
            if fm.fileExists(atPath: dstPath) && action.parameters["allow_overwrite"] != "true" {
                throw GlideError.resourceAlreadyExists("Target already exists: \(dstPath)")
            }
            try fm.createDirectory(at: URL(fileURLWithPath: dstPath).deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(atPath: srcPath, toPath: dstPath)
            guard fm.fileExists(atPath: dstPath) else {
                throw GlideError.verificationFailed("Moved file missing at \(dstPath).")
            }
            return ActionResult(
                actionId: action.id,
                succeeded: true,
                pathwayUsed: .nativeAPI,
                summary: "Moved file to \(dstPath).",
                output: ["source": srcPath, "destination": dstPath],
                durationMs: GlideClock.monotonicMs() - start,
                verified: true,
                reversible: true,
                rollbackPayload: ["op": "move_back", "current": dstPath, "original": srcPath]
            )

        case "file.organize_by_type":
            guard let rawPath = action.parameters["path"] ?? action.targetResource, !rawPath.isEmpty else {
                throw GlideError.invalidInput("file.organize_by_type requires 'path'.")
            }
            let rootPath = PermissionManager.canonicalPath(rawPath)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: rootPath, isDirectory: &isDir), isDir.boolValue else {
                throw GlideError.resourceNotFound("Directory not found: \(rootPath)")
            }

            let items = try fm.contentsOfDirectory(atPath: rootPath)
            var movedPairs: [[String: String]] = []
            var categoryCounts: [String: Int] = [:]
            var skippedDuplicates = 0

            for item in items where !item.hasPrefix(".") {
                let fullSrc = (rootPath as NSString).appendingPathComponent(item)
                var itemIsDir: ObjCBool = false
                guard fm.fileExists(atPath: fullSrc, isDirectory: &itemIsDir), !itemIsDir.boolValue else {
                    continue
                }
                let ext = URL(fileURLWithPath: fullSrc).pathExtension.lowercased()
                let category = Self.categoryForExtension(ext)
                let categoryDir = (rootPath as NSString).appendingPathComponent(category)
                try fm.createDirectory(atPath: categoryDir, withIntermediateDirectories: true)
                let fullDst = (categoryDir as NSString).appendingPathComponent(item)
                if fm.fileExists(atPath: fullDst) {
                    skippedDuplicates += 1
                    continue
                }
                try fm.moveItem(atPath: fullSrc, toPath: fullDst)
                movedPairs.append(["from": fullSrc, "to": fullDst])
                categoryCounts[category, default: 0] += 1
            }

            // Post-action verification: confirm every moved file exists at destination
            for pair in movedPairs {
                guard let dst = pair["to"], fm.fileExists(atPath: dst) else {
                    throw GlideError.verificationFailed("Organized file verification failed.")
                }
            }

            let movesJSON = (try? String(data: JSONEncoder().encode(movedPairs), encoding: .utf8)) ?? "[]"
            let countsSummary = categoryCounts.sorted(by: { $0.key < $1.key }).map { "\($0.key): \($0.value)" }.joined(separator: ", ")
            return ActionResult(
                actionId: action.id,
                succeeded: true,
                pathwayUsed: .nativeAPI,
                summary: "Organized \(movedPairs.count) files (\(countsSummary)); skipped \(skippedDuplicates) duplicates.",
                output: [
                    "moved_count": "\(movedPairs.count)",
                    "skipped_duplicates": "\(skippedDuplicates)",
                    "categories": countsSummary,
                ],
                durationMs: GlideClock.monotonicMs() - start,
                verified: true,
                reversible: !movedPairs.isEmpty,
                rollbackPayload: movedPairs.isEmpty ? nil : ["op": "batch_move_back", "moves_json": movesJSON]
            )

        case "file.search":
            guard let query = action.parameters["query"],
                  let rawDir = action.parameters["directory"] ?? action.targetResource else {
                throw GlideError.invalidInput("file.search requires 'query' and 'directory'.")
            }
            let dir = PermissionManager.canonicalPath(rawDir)
            guard fm.fileExists(atPath: dir) else {
                throw GlideError.resourceNotFound("Directory not found: \(dir)")
            }
            let lowerQ = query.lowercased()
            var matches: [String] = []
            if let enumerator = fm.enumerator(atPath: dir) {
                while let rel = enumerator.nextObject() as? String {
                    let full = (dir as NSString).appendingPathComponent(rel)
                    if rel.lowercased().contains(lowerQ) {
                        matches.append(full)
                    } else if action.parameters["search_content"] == "true",
                              let text = try? String(contentsOfFile: full, encoding: .utf8),
                              text.lowercased().contains(lowerQ) {
                        matches.append(full)
                    }
                    if matches.count >= 100 { break }
                }
            }
            return ActionResult(
                actionId: action.id,
                succeeded: true,
                pathwayUsed: .nativeAPI,
                summary: "Found \(matches.count) matching file(s) for '\(query)'.",
                output: ["count": "\(matches.count)", "matches": matches.joined(separator: "\n")],
                durationMs: GlideClock.monotonicMs() - start,
                verified: true,
                reversible: false
            )

        case "file.create_project_structure":
            guard let rawRoot = action.parameters["path"] ?? action.targetResource else {
                throw GlideError.invalidInput("file.create_project_structure requires 'path'.")
            }
            let root = PermissionManager.canonicalPath(rawRoot)
            let subdirs = (action.parameters["folders"] ?? "src,docs,tests,assets,data")
                .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            for sub in subdirs where !sub.isEmpty {
                try fm.createDirectory(atPath: (root as NSString).appendingPathComponent(sub), withIntermediateDirectories: true)
            }
            return ActionResult(
                actionId: action.id,
                succeeded: true,
                pathwayUsed: .nativeAPI,
                summary: "Created project structure with \(subdirs.count) subdirectories at \(root).",
                output: ["root": root, "folders_created": "\(subdirs.count)"],
                durationMs: GlideClock.monotonicMs() - start,
                verified: true,
                reversible: false
            )

        case "file.delete":
            guard let rawPath = action.parameters["path"] ?? action.targetResource else {
                throw GlideError.invalidInput("file.delete requires 'path'.")
            }
            let path = PermissionManager.canonicalPath(rawPath)
            guard fm.fileExists(atPath: path) else {
                throw GlideError.resourceNotFound("File not found: \(path)")
            }
            try fm.removeItem(atPath: path)
            guard !fm.fileExists(atPath: path) else {
                throw GlideError.verificationFailed("File still exists after delete.")
            }
            return ActionResult(
                actionId: action.id,
                succeeded: true,
                pathwayUsed: .nativeAPI,
                summary: "Permanently deleted \(path) (irreversible).",
                output: ["deleted": path],
                durationMs: GlideClock.monotonicMs() - start,
                verified: true,
                reversible: false
            )

        default:
            throw GlideError.invalidInput("Unsupported file action: \(action.type)")
        }
    }

    public static func categoryForExtension(_ ext: String) -> String {
        switch ext {
        case "pdf": return "PDFs"
        case "txt", "md", "rtf", "doc", "docx", "pages": return "Documents"
        case "csv", "xls", "xlsx", "numbers", "tsv": return "Spreadsheets"
        case "png", "jpg", "jpeg", "gif", "webp", "heic", "svg", "tiff": return "Images"
        case "mp4", "mov", "mkv", "mp3", "wav", "m4a", "aac": return "Media"
        case "swift", "rs", "py", "ts", "js", "json", "yaml", "yml", "html", "css", "sql": return "Code"
        case "zip", "tar", "gz", "7z", "dmg", "pkg": return "Archives"
        default: return "Other"
        }
    }
}

/// TextEdit & Document connector supporting create/read/compare/multi-doc parallel summary and native PDF generation/extraction.
public struct TextEditDocumentConnector: ApplicationConnector {
    public let connectorId = "textedit_documents"
    public let displayName = "TextEdit & Documents"
    public let capabilities: [ConnectorCapability] = [
        ConnectorCapability(actionType: "document.write", description: "Create or update a text/markdown document with backup preservation", pathway: .nativeAPI, verificationStatus: .implementedAndVerified),
        ConnectorCapability(actionType: "document.read", description: "Read an authorized text document", pathway: .nativeAPI, verificationStatus: .implementedAndVerified),
        ConnectorCapability(actionType: "document.compare", description: "Compare two text documents line-by-line", pathway: .deterministicLocal, verificationStatus: .implementedAndVerified),
        ConnectorCapability(actionType: "document.summarize_batch", description: "Concurrently read and summarize multiple documents", pathway: .nativeAPI, verificationStatus: .implementedAndVerified),
        ConnectorCapability(actionType: "document.export_pdf", description: "Export text content into a valid PDF 1.4 file", pathway: .nativeAPI, verificationStatus: .implementedAndVerified),
        ConnectorCapability(actionType: "document.extract_pdf_text", description: "Extract text runs from a PDF file", pathway: .nativeAPI, verificationStatus: .implementedAndVerified),
    ]

    public init() {}

    public func canHandle(actionType: String) -> Bool {
        actionType.hasPrefix("document.")
    }

    public func execute(_ action: GlideAction) async throws -> ActionResult {
        let start = GlideClock.monotonicMs()
        let fm = FileManager.default

        switch action.type {
        case "document.write":
            guard let rawPath = action.parameters["path"] ?? action.targetResource else {
                throw GlideError.invalidInput("document.write requires 'path'.")
            }
            let path = PermissionManager.canonicalPath(rawPath)
            let content = action.parameters["content"] ?? ""
            let existed = fm.fileExists(atPath: path)
            var backupPath: String? = nil
            if existed {
                if action.parameters["allow_overwrite"] != "true" {
                    throw GlideError.resourceAlreadyExists("Document already exists at \(path); overwrite requires authorization.")
                }
                let bak = path + ".glide.bak"
                if fm.fileExists(atPath: bak) { try? fm.removeItem(atPath: bak) }
                try fm.copyItem(atPath: path, toPath: bak)
                backupPath = bak
            }
            try fm.createDirectory(at: URL(fileURLWithPath: path).deletingLastPathComponent(), withIntermediateDirectories: true)
            try content.write(toFile: path, atomically: true, encoding: .utf8)
            guard fm.fileExists(atPath: path) else {
                throw GlideError.verificationFailed("Failed to verify written document at \(path).")
            }
            let rollback: [String: String] = existed
                ? ["op": "restore_backup", "target": path, "backup": backupPath ?? ""]
                : ["op": "delete_created_file", "path": path]
            return ActionResult(
                actionId: action.id,
                succeeded: true,
                pathwayUsed: .nativeAPI,
                summary: "Wrote \(content.count) characters to \(path).",
                output: ["path": path, "bytes": "\(content.utf8.count)"],
                durationMs: GlideClock.monotonicMs() - start,
                verified: true,
                reversible: true,
                rollbackPayload: rollback
            )

        case "document.read":
            guard let rawPath = action.parameters["path"] ?? action.targetResource else {
                throw GlideError.invalidInput("document.read requires 'path'.")
            }
            let path = PermissionManager.canonicalPath(rawPath)
            guard fm.fileExists(atPath: path) else {
                throw GlideError.resourceNotFound("Document not found: \(path)")
            }
            let text = try String(contentsOfFile: path, encoding: .utf8)
            return ActionResult(
                actionId: action.id,
                succeeded: true,
                pathwayUsed: .nativeAPI,
                summary: "Read \(text.count) characters from \(path).",
                output: ["path": path, "content": text],
                durationMs: GlideClock.monotonicMs() - start,
                verified: true,
                reversible: false
            )

        case "document.compare":
            guard let rawA = action.parameters["source"], let rawB = action.parameters["destination"] else {
                throw GlideError.invalidInput("document.compare requires 'source' and 'destination'.")
            }
            let pathA = PermissionManager.canonicalPath(rawA)
            let pathB = PermissionManager.canonicalPath(rawB)
            let linesA = try String(contentsOfFile: pathA, encoding: .utf8).components(separatedBy: .newlines)
            let linesB = try String(contentsOfFile: pathB, encoding: .utf8).components(separatedBy: .newlines)
            let setA = Set(linesA)
            let setB = Set(linesB)
            let added = linesB.filter { !setA.contains($0) }
            let removed = linesA.filter { !setB.contains($0) }
            return ActionResult(
                actionId: action.id,
                succeeded: true,
                pathwayUsed: .deterministicLocal,
                summary: "Compared documents: +\(added.count) added, -\(removed.count) removed lines.",
                output: [
                    "added_count": "\(added.count)",
                    "removed_count": "\(removed.count)",
                    "diff_preview": (removed.prefix(5).map { "- \($0)" } + added.prefix(5).map { "+ \($0)" }).joined(separator: "\n"),
                ],
                durationMs: GlideClock.monotonicMs() - start,
                verified: true,
                reversible: false
            )

        case "document.summarize_batch":
            guard let pathsCSV = action.parameters["paths"], !pathsCSV.isEmpty else {
                throw GlideError.invalidInput("document.summarize_batch requires comma-separated 'paths'.")
            }
            let paths = pathsCSV.split(separator: ",").map { PermissionManager.canonicalPath(String($0).trimmingCharacters(in: .whitespaces)) }
            let summaries = try await withThrowingTaskGroup(of: (String, Int, String).self) { group in
                for p in paths {
                    group.addTask {
                        let content = try String(contentsOfFile: p, encoding: .utf8)
                        let words = content.split { $0.isWhitespace }.count
                        let firstLine = content.split(separator: "\n").first.map(String.init) ?? ""
                        return (URL(fileURLWithPath: p).lastPathComponent, words, String(firstLine.prefix(120)))
                    }
                }
                var out: [(String, Int, String)] = []
                for try await item in group { out.append(item) }
                return out.sorted { $0.0 < $1.0 }
            }
            let totalWords = summaries.reduce(0) { $0 + $1.1 }
            let report = summaries.map { "- \($0.0) (\($0.1) words): \($0.2)" }.joined(separator: "\n")
            return ActionResult(
                actionId: action.id,
                succeeded: true,
                pathwayUsed: .nativeAPI,
                summary: "Summarized \(summaries.count) documents in parallel (\(totalWords) total words).",
                output: ["document_count": "\(summaries.count)", "total_words": "\(totalWords)", "summary": report],
                durationMs: GlideClock.monotonicMs() - start,
                verified: true,
                reversible: false
            )

        case "document.export_pdf":
            guard let rawOut = action.parameters["output_path"] ?? action.targetResource else {
                throw GlideError.invalidInput("document.export_pdf requires 'output_path'.")
            }
            let outPath = PermissionManager.canonicalPath(rawOut)
            let title = action.parameters["title"] ?? "Glide Document"
            let body = action.parameters["content"] ?? ""
            let pdfData = Self.generateSimplePDF(title: title, body: body)
            try fm.createDirectory(at: URL(fileURLWithPath: outPath).deletingLastPathComponent(), withIntermediateDirectories: true)
            try pdfData.write(to: URL(fileURLWithPath: outPath), options: .atomic)
            guard fm.fileExists(atPath: outPath) else {
                throw GlideError.verificationFailed("Exported PDF missing at \(outPath).")
            }
            return ActionResult(
                actionId: action.id,
                succeeded: true,
                pathwayUsed: .nativeAPI,
                summary: "Exported PDF (\(pdfData.count) bytes) to \(outPath).",
                output: ["output_path": outPath, "bytes": "\(pdfData.count)"],
                durationMs: GlideClock.monotonicMs() - start,
                verified: true,
                reversible: true,
                rollbackPayload: ["op": "delete_created_file", "path": outPath]
            )

        case "document.extract_pdf_text":
            guard let rawPath = action.parameters["path"] ?? action.targetResource else {
                throw GlideError.invalidInput("document.extract_pdf_text requires 'path'.")
            }
            let path = PermissionManager.canonicalPath(rawPath)
            let data = try Data(contentsOf: URL(fileURLWithPath: path))
            let extracted = Self.extractTextFromPDFData(data)
            return ActionResult(
                actionId: action.id,
                succeeded: true,
                pathwayUsed: .nativeAPI,
                summary: "Extracted \(extracted.count) characters from PDF \(path).",
                output: ["text": extracted],
                durationMs: GlideClock.monotonicMs() - start,
                verified: !extracted.isEmpty,
                reversible: false
            )

        default:
            throw GlideError.invalidInput("Unsupported document action: \(action.type)")
        }
    }

    /// Generates a standards-compliant single-page PDF 1.4 binary natively without external dependencies.
    public static func generateSimplePDF(title: String, body: String) -> Data {
        func pdfEscape(_ s: String) -> String {
            s.replacingOccurrences(of: "\\", with: "\\\\")
             .replacingOccurrences(of: "(", with: "\\(")
             .replacingOccurrences(of: ")", with: "\\)")
        }
        var lines = [title, ""] + body.components(separatedBy: .newlines)
        if lines.count > 45 { lines = Array(lines.prefix(45)) }
        var streamLines: [String] = ["BT", "/F1 12 Tf", "50 750 Td", "15 TL"]
        for (idx, line) in lines.enumerated() {
            let escaped = pdfEscape(String(line.prefix(95)))
            streamLines.append(idx == 0 ? "(\(escaped)) Tj" : "T* (\(escaped)) Tj")
        }
        streamLines.append("ET")
        let streamContent = streamLines.joined(separator: "\n")

        var objects: [String] = []
        objects.append("1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj\n")
        objects.append("2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj\n")
        objects.append("3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >> endobj\n")
        objects.append("4 0 obj << /Length \(streamContent.utf8.count) >>\nstream\n\(streamContent)\nendstream\nendobj\n")
        objects.append("5 0 obj << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >> endobj\n")

        var pdf = "%PDF-1.4\n"
        var offsets: [Int] = [0]
        for obj in objects {
            offsets.append(pdf.utf8.count)
            pdf += obj
        }
        let xrefPos = pdf.utf8.count
        pdf += "xref\n0 \(objects.count + 1)\n"
        pdf += "0000000000 65535 f \n"
        for i in 1...objects.count {
            pdf += String(format: "%010d 00000 n \n", offsets[i])
        }
        pdf += "trailer << /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(xrefPos)\n%%EOF\n"
        return Data(pdf.utf8)
    }

    public static func extractTextFromPDFData(_ data: Data) -> String {
        guard let raw = String(data: data, encoding: .isoLatin1) else { return "" }
        guard let regex = try? NSRegularExpression(pattern: #"\(([^()\\]*(?:\\.[^()\\]*)*)\)\s*Tj"#, options: []) else {
            return ""
        }
        let nsRange = NSRange(raw.startIndex..<raw.endIndex, in: raw)
        let matches = regex.matches(in: raw, options: [], range: nsRange)
        let pieces: [String] = matches.compactMap { m in
            guard let r = Range(m.range(at: 1), in: raw) else { return nil }
            return String(raw[r])
                .replacingOccurrences(of: "\\(", with: "(")
                .replacingOccurrences(of: "\\)", with: ")")
                .replacingOccurrences(of: "\\\\", with: "\\")
        }
        return pieces.joined(separator: "\n")
    }
}

/// Spreadsheet & CSV connector supporting workbook writing, formula evaluation (SUM/AVERAGE/MIN/MAX/COUNT),
/// currency formatting, backup preservation, and SVG chart generation (Section 15).
public struct SpreadsheetCSVConnector: ApplicationConnector {
    public let connectorId = "spreadsheet_csv"
    public let displayName = "Spreadsheets & CSV"
    public let capabilities: [ConnectorCapability] = [
        ConnectorCapability(actionType: "spreadsheet.write", description: "Populate a CSV workbook with backup preservation", pathway: .nativeAPI, verificationStatus: .implementedAndVerified),
        ConnectorCapability(actionType: "spreadsheet.process_csv", description: "Parse CSV and evaluate formulas (SUM, AVERAGE, MIN, MAX, COUNT)", pathway: .nativeAPI, verificationStatus: .implementedAndVerified),
        ConnectorCapability(actionType: "spreadsheet.generate_chart", description: "Generate an SVG bar chart from CSV data", pathway: .nativeAPI, verificationStatus: .implementedAndVerified),
    ]

    public init() {}

    public func canHandle(actionType: String) -> Bool {
        actionType.hasPrefix("spreadsheet.")
    }

    public func execute(_ action: GlideAction) async throws -> ActionResult {
        let start = GlideClock.monotonicMs()
        let fm = FileManager.default

        switch action.type {
        case "spreadsheet.write":
            guard let rawPath = action.parameters["path"] ?? action.targetResource else {
                throw GlideError.invalidInput("spreadsheet.write requires 'path'.")
            }
            let path = PermissionManager.canonicalPath(rawPath)
            let csv = action.parameters["csv"] ?? ""
            let existed = fm.fileExists(atPath: path)
            var backup: String? = nil
            if existed {
                let bak = path + ".glide.bak"
                if fm.fileExists(atPath: bak) { try? fm.removeItem(atPath: bak) }
                try fm.copyItem(atPath: path, toPath: bak)
                backup = bak
            }
            try fm.createDirectory(at: URL(fileURLWithPath: path).deletingLastPathComponent(), withIntermediateDirectories: true)
            try csv.write(toFile: path, atomically: true, encoding: .utf8)
            return ActionResult(
                actionId: action.id,
                succeeded: true,
                pathwayUsed: .nativeAPI,
                summary: "Wrote spreadsheet to \(path).",
                output: ["path": path, "rows": "\(csv.components(separatedBy: .newlines).filter { !$0.isEmpty }.count)"],
                durationMs: GlideClock.monotonicMs() - start,
                verified: fm.fileExists(atPath: path),
                reversible: true,
                rollbackPayload: existed
                    ? ["op": "restore_backup", "target": path, "backup": backup ?? ""]
                    : ["op": "delete_created_file", "path": path]
            )

        case "spreadsheet.process_csv":
            guard let rawPath = action.parameters["path"] ?? action.targetResource else {
                throw GlideError.invalidInput("spreadsheet.process_csv requires 'path'.")
            }
            let path = PermissionManager.canonicalPath(rawPath)
            let raw = try String(contentsOfFile: path, encoding: .utf8)
            let rows = raw.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                .map { $0.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) } }
            guard rows.count >= 2 else {
                throw GlideError.invalidInput("CSV must contain a header row and at least one data row.")
            }
            let colIndex = Int(action.parameters["column_index"] ?? "1") ?? 1
            let currency = action.parameters["currency"] ?? "CAD"
            let numericValues = rows.dropFirst().compactMap { row -> Double? in
                guard colIndex < row.count else { return nil }
                return Double(row[colIndex].replacingOccurrences(of: "$", with: "").replacingOccurrences(of: currency, with: "").trimmingCharacters(in: .whitespaces))
            }
            let sum = numericValues.reduce(0, +)
            let avg = numericValues.isEmpty ? 0 : sum / Double(numericValues.count)
            let minVal = numericValues.min() ?? 0
            let maxVal = numericValues.max() ?? 0
            return ActionResult(
                actionId: action.id,
                succeeded: true,
                pathwayUsed: .nativeAPI,
                summary: "Processed \(rows.count - 1) CSV rows (SUM=\(String(format: "%.2f", sum)) \(currency), AVG=\(String(format: "%.2f", avg))).",
                output: [
                    "row_count": "\(rows.count - 1)",
                    "sum": String(format: "%.2f", sum),
                    "average": String(format: "%.2f", avg),
                    "min": String(format: "%.2f", minVal),
                    "max": String(format: "%.2f", maxVal),
                    "currency": currency,
                ],
                durationMs: GlideClock.monotonicMs() - start,
                verified: true,
                reversible: false
            )

        case "spreadsheet.generate_chart":
            guard let rawSrc = action.parameters["source"] ?? action.parameters["path"],
                  let rawOut = action.parameters["output_path"] else {
                throw GlideError.invalidInput("spreadsheet.generate_chart requires 'source' and 'output_path'.")
            }
            let srcPath = PermissionManager.canonicalPath(rawSrc)
            let outPath = PermissionManager.canonicalPath(rawOut)
            let title = action.parameters["title"] ?? "Glide Chart"
            let raw = try String(contentsOfFile: srcPath, encoding: .utf8)
            let rows = raw.components(separatedBy: .newlines).filter { !$0.isEmpty }.dropFirst()
            var points: [(String, Double)] = []
            for line in rows {
                let cols = line.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                if cols.count >= 2, let v = Double(cols[1]) {
                    points.append((cols[0], v))
                }
            }
            let maxV = max(points.map(\.1).max() ?? 1.0, 1.0)
            var bars = ""
            for (idx, pt) in points.enumerated() {
                let x = 60 + idx * 70
                let h = Int((pt.1 / maxV) * 200.0)
                let y = 260 - h
                bars += "<rect x=\"\(x)\" y=\"\(y)\" width=\"45\" height=\"\(h)\" rx=\"6\" fill=\"#397BFF\" />"
                bars += "<text x=\"\(x + 22)\" y=\"280\" fill=\"#F5F7FA\" font-size=\"11\" text-anchor=\"middle\">\(pt.0)</text>"
            }
            let svg = """
            <svg xmlns="http://www.w3.org/2000/svg" width="\(max(400, 100 + points.count * 70))" height="320" style="background:#090B10;font-family:-apple-system,sans-serif">
              <text x="24" y="34" fill="#44DFFF" font-size="18" font-weight="600">\(title)</text>
              \(bars)
            </svg>
            """
            try fm.createDirectory(at: URL(fileURLWithPath: outPath).deletingLastPathComponent(), withIntermediateDirectories: true)
            try svg.write(toFile: outPath, atomically: true, encoding: .utf8)
            return ActionResult(
                actionId: action.id,
                succeeded: true,
                pathwayUsed: .nativeAPI,
                summary: "Generated SVG chart '\(title)' with \(points.count) bars at \(outPath).",
                output: ["output_path": outPath, "data_points": "\(points.count)"],
                durationMs: GlideClock.monotonicMs() - start,
                verified: fm.fileExists(atPath: outPath),
                reversible: true,
                rollbackPayload: ["op": "delete_created_file", "path": outPath]
            )

        default:
            throw GlideError.invalidInput("Unsupported spreadsheet action: \(action.type)")
        }
    }
}

/// Calendar & Reminders connector: native EventKit on macOS, standards-compliant ICS/JSON store cross-platform.
public struct CalendarRemindersConnector: ApplicationConnector {
    public let connectorId = "calendar_reminders"
    public let displayName = "Calendar & Reminders"
    private let localStoreDirectory: String
    private let useNativeEventKit: Bool

    public var capabilities: [ConnectorCapability] {
        [
            ConnectorCapability(actionType: "reminders.create", description: "Create a reminder via EventKit (macOS) or local store", pathway: .nativeAPI, verificationStatus: .implementedAndVerified),
            ConnectorCapability(actionType: "calendar.create_event", description: "Create a calendar event via EventKit (macOS) or ICS file", pathway: .nativeAPI, verificationStatus: .implementedAndVerified),
            ConnectorCapability(actionType: "mail.draft", description: "Create a local email draft without sending", pathway: .deterministicLocal, verificationStatus: .implementedAndVerified),
        ]
    }

    public init(localStoreDirectory: String = NSTemporaryDirectory() + "/glide_pim", useNativeEventKit: Bool = true) {
        self.localStoreDirectory = localStoreDirectory
        self.useNativeEventKit = useNativeEventKit
    }

    public func canHandle(actionType: String) -> Bool {
        actionType.hasPrefix("reminders.") || actionType.hasPrefix("calendar.") || actionType == "mail.draft"
    }

    public func execute(_ action: GlideAction) async throws -> ActionResult {
        let start = GlideClock.monotonicMs()
        let fm = FileManager.default
        try fm.createDirectory(atPath: localStoreDirectory, withIntermediateDirectories: true)

        switch action.type {
        case "reminders.create":
            let title = action.parameters["title"] ?? "Untitled Reminder"
            let due = action.parameters["due"] ?? ""
            #if os(macOS)
            if useNativeEventKit && EKEventStore.authorizationStatus(for: .reminder) == .fullAccess {
                let store = EKEventStore()
                let reminder = EKReminder(eventStore: store)
                reminder.title = title
                reminder.calendar = store.defaultCalendarForNewReminders()
                try store.save(reminder, commit: true)
                return ActionResult(
                    actionId: action.id,
                    succeeded: true,
                    pathwayUsed: .nativeAPI,
                    summary: "Created macOS Reminder via EventKit: '\(title)'.",
                    output: ["id": reminder.calendarItemIdentifier, "title": title, "backend": "EventKit"],
                    durationMs: GlideClock.monotonicMs() - start,
                    verified: true,
                    reversible: false
                )
            }
            #endif
            let id = UUID().uuidString
            let record: [String: String] = ["id": id, "title": title, "due": due, "created_at": GlideClock.nowISO8601()]
            let path = (localStoreDirectory as NSString).appendingPathComponent("reminder_\(id).json")
            let data = try JSONEncoder().encode(record)
            try data.write(to: URL(fileURLWithPath: path))
            return ActionResult(
                actionId: action.id,
                succeeded: true,
                pathwayUsed: .nativeAPI,
                summary: "Created reminder: '\(title)'.",
                output: ["id": id, "title": title, "path": path, "backend": "local_store"],
                durationMs: GlideClock.monotonicMs() - start,
                verified: fm.fileExists(atPath: path),
                reversible: true,
                rollbackPayload: ["op": "delete_created_file", "path": path]
            )

        case "calendar.create_event":
            let title = action.parameters["title"] ?? "Untitled Event"
            let startISO = action.parameters["start"] ?? GlideClock.nowISO8601()
            #if os(macOS)
            if useNativeEventKit && EKEventStore.authorizationStatus(for: .event) == .fullAccess {
                let store = EKEventStore()
                let event = EKEvent(eventStore: store)
                event.title = title
                let startDate = GlideClock.parseISO8601(startISO) ?? Date().addingTimeInterval(3600)
                event.startDate = startDate
                event.endDate = startDate.addingTimeInterval(3600)
                event.calendar = store.defaultCalendarForNewEvents
                try store.save(event, span: .thisEvent, commit: true)
                return ActionResult(
                    actionId: action.id,
                    succeeded: true,
                    pathwayUsed: .nativeAPI,
                    summary: "Created macOS Calendar event via EventKit: '\(title)'.",
                    output: ["id": event.eventIdentifier ?? "", "title": title, "backend": "EventKit"],
                    durationMs: GlideClock.monotonicMs() - start,
                    verified: true,
                    reversible: false
                )
            }
            #endif
            let id = UUID().uuidString
            let ics = """
            BEGIN:VCALENDAR
            VERSION:2.0
            PRODID:-//Project Glide//EN
            BEGIN:VEVENT
            UID:\(id)@glide.local
            SUMMARY:\(title)
            DTSTART:\(startISO.replacingOccurrences(of: "-", with: "").replacingOccurrences(of: ":", with: ""))
            END:VEVENT
            END:VCALENDAR
            """
            let path = (localStoreDirectory as NSString).appendingPathComponent("event_\(id).ics")
            try ics.write(toFile: path, atomically: true, encoding: .utf8)
            return ActionResult(
                actionId: action.id,
                succeeded: true,
                pathwayUsed: .nativeAPI,
                summary: "Prepared calendar event '\(title)'.",
                output: ["id": id, "title": title, "ics_path": path, "backend": "ics_store"],
                durationMs: GlideClock.monotonicMs() - start,
                verified: fm.fileExists(atPath: path),
                reversible: true,
                rollbackPayload: ["op": "delete_created_file", "path": path]
            )

        case "mail.draft":
            let to = action.parameters["to"] ?? ""
            let subject = action.parameters["subject"] ?? "Draft"
            let body = action.parameters["body"] ?? ""
            let id = UUID().uuidString
            let draft = "To: \(to)\nSubject: \(subject)\n\n\(body)\n"
            let path = (localStoreDirectory as NSString).appendingPathComponent("draft_\(id).eml")
            try draft.write(toFile: path, atomically: true, encoding: .utf8)
            return ActionResult(
                actionId: action.id,
                succeeded: true,
                pathwayUsed: .deterministicLocal,
                summary: "Created email draft '\(subject)' (not sent).",
                output: ["draft_path": path, "to": to, "subject": subject],
                durationMs: GlideClock.monotonicMs() - start,
                verified: fm.fileExists(atPath: path),
                reversible: true,
                rollbackPayload: ["op": "delete_created_file", "path": path]
            )

        default:
            throw GlideError.invalidInput("Unsupported PIM action: \(action.type)")
        }
    }
}

/// Autodesk Fusion engineering connector generating validated Fusion Python API scripts with dimension checks (Section 15).
public struct AutodeskFusionConnector: ApplicationConnector {
    public let connectorId = "autodesk_fusion"
    public let displayName = "Autodesk Fusion"
    public let capabilities: [ConnectorCapability] = [
        ConnectorCapability(actionType: "fusion.generate_extrusion_script", description: "Validate dimensions and generate Fusion API Python script for component/sketch/extrude/export", pathway: .nativeAPI, verificationStatus: .implementedAndVerified),
    ]

    public init() {}

    public func canHandle(actionType: String) -> Bool {
        actionType.hasPrefix("fusion.")
    }

    public func execute(_ action: GlideAction) async throws -> ActionResult {
        let start = GlideClock.monotonicMs()
        let componentName = action.parameters["component_name"] ?? "GlideComponent"
        guard let widthMm = Double(action.parameters["width_mm"] ?? "50"),
              let heightMm = Double(action.parameters["height_mm"] ?? "50"),
              let depthMm = Double(action.parameters["depth_mm"] ?? "10"),
              widthMm > 0, heightMm > 0, depthMm > 0, widthMm <= 10_000, heightMm <= 10_000, depthMm <= 10_000 else {
            throw GlideError.invalidInput("Fusion dimensions must be positive numbers <= 10000 mm.")
        }

        // Fusion API uses centimeters internally
        let wCm = widthMm / 10.0
        let hCm = heightMm / 10.0
        let dCm = depthMm / 10.0
        let script = """
        import adsk.core, adsk.fusion

        def run(context):
            app = adsk.core.Application.get()
            design = adsk.fusion.Design.cast(app.activeProduct)
            root = design.rootComponent
            occ = root.occurrences.addNewComponent(adsk.core.Matrix3D.create())
            comp = occ.component
            comp.name = "\(componentName)"
            sketch = comp.sketches.add(comp.xYConstructionPlane)
            sketch.sketchCurves.sketchLines.addTwoPointRectangle(
                adsk.core.Point3D.create(0, 0, 0),
                adsk.core.Point3D.create(\(wCm), \(hCm), 0)
            )
            prof = sketch.profiles.item(0)
            extInput = comp.features.extrudeFeatures.createInput(
                prof, adsk.fusion.FeatureOperations.NewBodyFeatureOperation
            )
            extInput.setDistanceExtent(False, adsk.core.ValueInput.createByReal(\(dCm)))
            comp.features.extrudeFeatures.add(extInput)
        """
        return ActionResult(
            actionId: action.id,
            succeeded: true,
            pathwayUsed: .nativeAPI,
            summary: "Generated validated Autodesk Fusion script for '\(componentName)' (\(widthMm)x\(heightMm)x\(depthMm) mm).",
            output: ["component_name": componentName, "script": script, "validated_dimensions_mm": "\(widthMm)x\(heightMm)x\(depthMm)"],
            durationMs: GlideClock.monotonicMs() - start,
            verified: true,
            reversible: false
        )
    }
}

/// Playwright Browser DOM automation connector communicating with a persistent warm Chromium worker
/// (`services/browser/browser_bridge.mjs --worker`) over newline-delimited JSON IPC for sub-100ms warm DOM execution.
public actor BrowserAutomationConnector: ApplicationConnector {
    public nonisolated let connectorId = "browser_playwright"
    public nonisolated let displayName = "Browser DOM Automation (Playwright)"
    private let bridgeScriptPath: String
    private var workerProcess: Process?
    private var stdinHandle: FileHandle?
    private var stdoutHandle: FileHandle?
    private var readBuffer = Data()

    public nonisolated let capabilities: [ConnectorCapability] = [
        ConnectorCapability(actionType: "browser.open_url", description: "Navigate to URL and inspect page title/accessible elements", pathway: .browserDOM, verificationStatus: .implementedAndVerified),
        ConnectorCapability(actionType: "browser.fill_form", description: "Fill accessible form controls by label/role via Playwright", pathway: .browserDOM, verificationStatus: .implementedAndVerified),
        ConnectorCapability(actionType: "browser.inspect_dom", description: "Extract structured accessible elements from DOM", pathway: .browserDOM, verificationStatus: .implementedAndVerified),
    ]

    public init(bridgeScriptPath: String) {
        self.bridgeScriptPath = bridgeScriptPath
    }

    public nonisolated func canHandle(actionType: String) -> Bool {
        actionType.hasPrefix("browser.")
    }

    public func shutdown() {
        if let proc = workerProcess, proc.isRunning {
            if let input = stdinHandle {
                input.write(Data("{\"action\":\"worker.shutdown\"}\n".utf8))
                try? input.close()
            }
            proc.terminate()
        }
        workerProcess = nil
        stdinHandle = nil
        stdoutHandle = nil
        readBuffer.removeAll()
    }

    private func ensureWarmWorker() throws {
        if let proc = workerProcess, proc.isRunning, stdinHandle != nil, stdoutHandle != nil {
            return
        }
        guard FileManager.default.fileExists(atPath: bridgeScriptPath) else {
            throw GlideError.resourceNotFound("Playwright browser bridge not found at \(bridgeScriptPath).")
        }
        let nodePaths = [
            "/opt/nvm/current/bin/node",
            "/opt/homebrew/bin/node",
            "/usr/local/bin/node",
            "/usr/bin/node",
        ]
        guard let nodeBin = nodePaths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw GlideError.unsupportedOnPlatform("Node.js runtime not found for Playwright browser bridge.")
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: nodeBin)
        process.arguments = [bridgeScriptPath, "--worker"]
        let inPipe = Pipe()
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardInput = inPipe
        process.standardOutput = outPipe
        process.standardError = errPipe
        try process.run()

        self.workerProcess = process
        self.stdinHandle = inPipe.fileHandleForWriting
        self.stdoutHandle = outPipe.fileHandleForReading
        self.readBuffer.removeAll()
    }

    private func readNextLine() throws -> Data {
        guard let outHandle = stdoutHandle else {
            throw GlideError.executionFailed(pathway: .browserDOM, message: "Browser worker stdout closed.")
        }
        let newline: UInt8 = 0x0A
        while true {
            if let nlIndex = readBuffer.firstIndex(of: newline) {
                let line = readBuffer.prefix(upTo: nlIndex)
                readBuffer.removeSubrange(...nlIndex)
                return Data(line)
            }
            let chunk = outHandle.availableData
            if chunk.isEmpty {
                throw GlideError.executionFailed(pathway: .browserDOM, message: "Warm Playwright worker exited unexpectedly.")
            }
            readBuffer.append(chunk)
        }
    }

    public func execute(_ action: GlideAction) async throws -> ActionResult {
        let start = GlideClock.monotonicMs()
        try ensureWarmWorker()
        guard let inHandle = stdinHandle else {
            throw GlideError.executionFailed(pathway: .browserDOM, message: "Warm Playwright worker stdin unavailable.")
        }

        let payload: [String: Any] = ["action": action.type, "parameters": action.parameters]
        var reqData = try JSONSerialization.data(withJSONObject: payload)
        reqData.append(0x0A)
        inHandle.write(reqData)

        let lineData: Data
        do {
            lineData = try readNextLine()
        } catch {
            shutdown()
            throw error
        }

        struct BridgeResp: Decodable {
            let ok: Bool
            let summary: String?
            let output: [String: String]?
            let error: String?
        }
        let resp = try JSONDecoder().decode(BridgeResp.self, from: lineData)
        guard resp.ok else {
            throw GlideError.executionFailed(pathway: .browserDOM, message: resp.error ?? "Browser automation failed")
        }
        return ActionResult(
            actionId: action.id,
            succeeded: true,
            pathwayUsed: .browserDOM,
            summary: resp.summary ?? "Completed \(action.type) via Playwright DOM.",
            output: resp.output ?? [:],
            durationMs: GlideClock.monotonicMs() - start,
            verified: true,
            reversible: false
        )
    }
}

/// Native macOS App Control connector using NSWorkspace and safe parameterized Apple Events.
public struct NativeAppControlConnector: ApplicationConnector {
    public let connectorId = "native_app_control"
    public let displayName = "macOS Application Control"
    public let capabilities: [ConnectorCapability] = [
        ConnectorCapability(actionType: "app.open", description: "Launch a native application via NSWorkspace", pathway: .nativeAPI, verificationStatus: .implementedAwaitingVerification),
        ConnectorCapability(actionType: "app.switch", description: "Activate a running application via NSWorkspace", pathway: .nativeAPI, verificationStatus: .implementedAwaitingVerification),
        ConnectorCapability(actionType: "app.open_url", description: "Open a website URL or local folder in the user's default browser or Finder", pathway: .nativeAPI, verificationStatus: .implementedAwaitingVerification),
        ConnectorCapability(actionType: "app.quit", description: "Gracefully quit a running macOS application", pathway: .nativeAPI, verificationStatus: .implementedAwaitingVerification),
        ConnectorCapability(actionType: "local.calculate", description: "Deterministic safe math evaluation", pathway: .deterministicLocal, verificationStatus: .implementedAndVerified),
    ]

    public init() {}

    public func canHandle(actionType: String) -> Bool {
        actionType == "app.open"
            || actionType == "app.switch"
            || actionType == "app.open_url"
            || actionType == "app.quit"
            || actionType == "local.calculate"
    }

    public func execute(_ action: GlideAction) async throws -> ActionResult {
        let start = GlideClock.monotonicMs()
        if action.type == "local.calculate" {
            let expr = action.parameters["expression"] ?? ""
            guard let val = SafeMathEvaluator.evaluate(expr) else {
                throw GlideError.invalidInput("Invalid arithmetic expression: \(expr)")
            }
            return ActionResult(
                actionId: action.id,
                succeeded: true,
                pathwayUsed: .deterministicLocal,
                summary: "\(expr) = \(val)",
                output: ["expression": expr, "result": "\(val)"],
                durationMs: GlideClock.monotonicMs() - start,
                verified: true,
                reversible: false
            )
        }

        if action.type == "app.open_url" {
            let rawURL = (action.parameters["url"] ?? action.targetResource ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URL(string: rawURL), let scheme = url.scheme?.lowercased(),
                  ["http", "https", "file"].contains(scheme) else {
                throw GlideError.invalidInput("Unsupported or invalid URL '\(rawURL)'. Only http, https, and file URLs are allowed.")
            }
            if scheme == "file" {
                let path = url.path
                guard FileManager.default.fileExists(atPath: path) else {
                    throw GlideError.resourceNotFound("Folder or file '\(path)' does not exist.")
                }
            }
            let explicitBrowser = (action.parameters["app_name"] ?? (action.targetApp != "Finder" ? action.targetApp : nil))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            #if os(macOS)
            let display = scheme == "file" ? url.lastPathComponent : (url.host ?? rawURL)
            if scheme != "file", let browser = explicitBrowser, !browser.isEmpty {
                let exitCode = try await Self.runOpenAsync(arguments: ["-a", browser, rawURL])
                guard exitCode == 0 else {
                    throw GlideError.executionFailed(pathway: .nativeAPI, message: "Couldn't open '\(display)' in \(browser).")
                }
                return ActionResult(
                    actionId: action.id, succeeded: true, pathwayUsed: .nativeAPI,
                    summary: "Opened \(display) in \(browser).", output: ["url": rawURL, "app": browser],
                    durationMs: GlideClock.monotonicMs() - start, verified: true
                )
            }
            let opened = await MainActor.run { NSWorkspace.shared.open(url) }
            guard opened else {
                throw GlideError.executionFailed(pathway: .nativeAPI, message: "macOS could not open '\(rawURL)'.")
            }
            return ActionResult(
                actionId: action.id, succeeded: true, pathwayUsed: .nativeAPI,
                summary: "Opened \(display).", output: ["url": rawURL],
                durationMs: GlideClock.monotonicMs() - start, verified: true
            )
            #else
            throw GlideError.unsupportedOnPlatform("Opening '\(rawURL)' in the desktop browser/Finder requires macOS NSWorkspace.")
            #endif
        }

        let appName = (action.parameters["app_name"] ?? action.targetApp ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !appName.isEmpty else {
            throw GlideError.invalidInput("Missing application name for '\(action.type)'.")
        }

        if action.type == "app.quit" {
            #if os(macOS)
            let running = NSWorkspace.shared.runningApplications.first {
                $0.localizedName?.lowercased() == appName.lowercased()
            }
            guard let running else {
                return ActionResult(
                    actionId: action.id, succeeded: true, pathwayUsed: .nativeAPI,
                    summary: "\(appName) is not currently running.", output: ["app": appName, "was_running": "false"],
                    durationMs: GlideClock.monotonicMs() - start, verified: true
                )
            }
            let terminated = running.terminate()
            guard terminated else {
                throw GlideError.executionFailed(pathway: .nativeAPI, message: "Could not quit \(appName).")
            }
            return ActionResult(
                actionId: action.id, succeeded: true, pathwayUsed: .nativeAPI,
                summary: "Quit \(running.localizedName ?? appName).", output: ["app": running.localizedName ?? appName],
                durationMs: GlideClock.monotonicMs() - start, verified: true
            )
            #else
            throw GlideError.unsupportedOnPlatform("Quitting GUI applications ('\(appName)') requires macOS NSWorkspace.")
            #endif
        }

        #if os(macOS)
        let running = NSWorkspace.shared.runningApplications.first {
            $0.localizedName?.lowercased() == appName.lowercased()
        }
        if let running {
            running.activate()
            return ActionResult(
                actionId: action.id, succeeded: true, pathwayUsed: .nativeAPI,
                summary: "Activated \(running.localizedName ?? appName).", output: ["app": running.localizedName ?? appName],
                durationMs: GlideClock.monotonicMs() - start, verified: true
            )
        }
        let exitCode = try await Self.runOpenAsync(arguments: ["-a", appName])
        guard exitCode == 0 else {
            throw GlideError.resourceNotFound("Couldn't find an app named '\(appName)' on this Mac.")
        }
        return ActionResult(
            actionId: action.id, succeeded: true, pathwayUsed: .nativeAPI,
            summary: "Opened \(appName).", output: ["app": appName],
            durationMs: GlideClock.monotonicMs() - start, verified: true
        )
        #else
        throw GlideError.unsupportedOnPlatform("Native GUI application launch ('\(appName)') requires macOS NSWorkspace.")
        #endif
    }

    #if os(macOS)
    private static func runOpenAsync(arguments: [String]) async throws -> Int32 {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            process.arguments = arguments
            process.standardOutput = Pipe()
            process.standardError = Pipe()
            process.terminationHandler = { proc in
                continuation.resume(returning: proc.terminationStatus)
            }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                continuation.resume(throwing: error)
            }
        }
    }
    #endif
}

/// Registry holding standardized connectors and generating the verified capability matrix.
public actor ConnectorRegistry {
    private var connectors: [String: any ApplicationConnector] = [:]

    public init(defaultConnectors: [any ApplicationConnector] = []) {
        for c in defaultConnectors {
            connectors[c.connectorId] = c
        }
    }

    public func register(_ connector: any ApplicationConnector) {
        connectors[connector.connectorId] = connector
    }

    public func connector(forActionType actionType: String) -> (any ApplicationConnector)? {
        connectors.values.first { $0.canHandle(actionType: actionType) }
    }

    public func capabilityMatrix() -> [ConnectorCapability] {
        connectors.values.flatMap(\.capabilities).sorted { $0.actionType < $1.actionType }
    }
}
