import Foundation
import GlideCore
import GlideSecurity

/// All 10 memory categories defined in Section 13.
public enum MemoryCategory: String, Codable, CaseIterable, Sendable {
    case shortTerm = "short_term"
    case preference = "preference"
    case personalKnowledge = "personal_knowledge"
    case projectMemory = "project_memory"
    case applicationPreference = "application_preference"
    case workflowPattern = "workflow_pattern"
    case frequentCommand = "frequent_command"
    case taskHistory = "task_history"
    case correction = "correction"
    case userRule = "user_rule"
}

public struct MemoryRecord: Codable, Sendable, Equatable {
    public let id: String
    public let userId: String
    public let projectId: String?
    public let category: MemoryCategory
    public let key: String
    public let content: String
    public let tags: [String]
    public let confidence: Double
    public let version: Int
    public let sourceRationale: String
    public let expiresAt: String?
    public let createdAt: String
    public let updatedAt: String
}

public struct MemorySearchHit: Codable, Sendable, Equatable {
    public let record: MemoryRecord
    public let score: Double
    public let matchedVia: String
}

/// Deterministic local dense text embedder (128-dim L2-normalized token + char-trigram projection).
/// Enables instant offline semantic retrieval without external dependencies; swappable with local GGUF/MLX embedder.
public struct LocalTextEmbedder: Sendable {
    public let dimensions: Int
    public let modelId: String

    public init(dimensions: Int = 128, modelId: String = "glide-local-hash-embed-v1") {
        self.dimensions = dimensions
        self.modelId = modelId
    }

    public func embed(_ text: String) -> [Float] {
        var vector = [Float](repeating: 0, count: dimensions)
        let normalized = text.lowercased()
        let tokens = normalized.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        for token in tokens where !token.isEmpty {
            addFeature("w:\(token)", weight: 2.0, into: &vector)
            let chars = Array(token)
            if chars.count >= 3 {
                for i in 0...(chars.count - 3) {
                    let tri = String(chars[i...(i + 2)])
                    addFeature("t:\(tri)", weight: 0.7, into: &vector)
                }
            }
        }
        // L2 normalize
        let normSq = vector.reduce(Float(0)) { $0 + $1 * $1 }
        if normSq > 0 {
            let inv = 1.0 / sqrt(normSq)
            for i in 0..<dimensions { vector[i] *= inv }
        }
        return vector
    }

    public static func cosineSimilarity(_ a: [Float], _ b: [Float]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var dot: Float = 0
        for i in 0..<a.count { dot += a[i] * b[i] }
        return Double(dot)
    }

    public static func encodeBlob(_ vector: [Float]) -> Data {
        vector.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    public static func decodeBlob(_ data: Data) -> [Float] {
        let count = data.count / MemoryLayout<Float>.size
        var out = [Float](repeating: 0, count: count)
        _ = out.withUnsafeMutableBytes { data.copyBytes(to: $0) }
        return out
    }

    private func addFeature(_ feature: String, weight: Float, into vector: inout [Float]) {
        var h1: UInt64 = 14695981039346656037
        var h2: UInt64 = 1099511628211
        for byte in feature.utf8 {
            h1 = (h1 ^ UInt64(byte)) &* 1099511628211
            h2 = (h2 &* 31) &+ UInt64(byte)
        }
        let idx = Int(h1 % UInt64(dimensions))
        let sign: Float = (h2 & 1) == 0 ? 1.0 : -1.0
        vector[idx] += sign * weight
    }
}

/// Opt-in, local-first persistent memory engine with SQLite FTS5 + vector hybrid retrieval,
/// deduplication, versioning, provenance, per-project isolation, expiration, and sensitive-data guards.
public actor MemoryEngine {
    private let database: SQLiteDatabase
    private let redactor: SensitiveDataRedactor
    private let embedder: LocalTextEmbedder
    private var memoryEnabled: Bool = true

    public init(
        database: SQLiteDatabase,
        redactor: SensitiveDataRedactor = SensitiveDataRedactor(),
        embedder: LocalTextEmbedder = LocalTextEmbedder()
    ) {
        self.database = database
        self.redactor = redactor
        self.embedder = embedder
    }

    public func setMemoryEnabled(_ enabled: Bool) {
        self.memoryEnabled = enabled
    }

    public func isMemoryEnabled() -> Bool {
        memoryEnabled
    }

    public func createProject(id: String = UUID().uuidString, name: String, description: String = "", rootPath: String? = nil, userId: String = "default_user") async throws -> String {
        let now = GlideClock.nowISO8601()
        try await database.execute(
            "INSERT INTO projects (id, user_id, name, description, root_path, metadata_json, is_archived, created_at, updated_at) VALUES (?, ?, ?, ?, ?, '{}', 0, ?, ?);",
            parameters: [.text(id), .text(userId), .text(name), .text(description), rootPath.map(SQLiteValue.text) ?? .null, .text(now), .text(now)]
        )
        return id
    }

    /// Stores a memory with deduplication, versioning, provenance, FTS5 indexing, and local embedding.
    /// Rejects storage in private mode or when memory is disabled, and refuses raw secrets.
    @discardableResult
    public func remember(
        category: MemoryCategory,
        key: String,
        content: String,
        tags: [String] = [],
        projectId: String? = nil,
        confidence: Double = 1.0,
        sourceType: String = "user_explicit",
        sourceReference: String = "conversation",
        rationale: String = "Explicitly approved by user",
        expiresAt: String? = nil,
        operatingMode: OperatingMode = .act,
        userId: String = "default_user"
    ) async throws -> MemoryRecord {
        guard memoryEnabled && operatingMode.allowsPersistentMemory else {
            throw GlideError.policyViolation("Persistent memory is disabled in \(operatingMode.displayName) mode.")
        }
        if redactor.containsSensitiveData(content) {
            throw GlideError.policyViolation("Refused to store sensitive credentials, tokens, or payment secrets in memory.")
        }

        let cleanContent = content.trimmingCharacters(in: .whitespacesAndNewlines)
        let hash = fnvHash("\(projectId ?? "global")|\(category.rawValue)|\(key.lowercased())|\(cleanContent.lowercased())")
        let now = GlideClock.nowISO8601()
        let tagsJSON = (try? String(data: JSONEncoder().encode(tags), encoding: .utf8)) ?? "[]"

        // Deduplication check
        let existingHash = try await database.query(
            "SELECT id, version, created_at FROM memories WHERE content_hash = ? AND is_deleted = 0 LIMIT 1;",
            parameters: [.text(hash)]
        )
        if let row = existingHash.first, let existingId = row["id"]?.stringValue {
            let version = Int(row["version"]?.intValue ?? 1)
            let createdAt = row["created_at"]?.stringValue ?? now
            try await database.execute(
                "UPDATE memories SET confidence = ?, updated_at = ? WHERE id = ?;",
                parameters: [.double(min(1.0, max(0.0, confidence))), .text(now), .text(existingId)]
            )
            return MemoryRecord(
                id: existingId, userId: userId, projectId: projectId, category: category,
                key: key, content: cleanContent, tags: tags, confidence: confidence,
                version: version, sourceRationale: rationale, expiresAt: expiresAt,
                createdAt: createdAt, updatedAt: now
            )
        }

        // Versioning check for same key + scope
        let prevRows = try await database.query(
            "SELECT id, version FROM memories WHERE user_id = ? AND IFNULL(project_id, '') = ? AND category = ? AND key = ? AND is_deleted = 0 ORDER BY version DESC LIMIT 1;",
            parameters: [.text(userId), .text(projectId ?? ""), .text(category.rawValue), .text(key)]
        )
        let nextVersion = Int((prevRows.first?["version"]?.intValue ?? 0) + 1)
        let id = UUID().uuidString

        try await database.execute(
            """
            INSERT INTO memories (id, user_id, project_id, category, key, content, tags_json, confidence, version, content_hash, expires_at, is_deleted, created_at, updated_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, ?, ?);
            """,
            parameters: [
                .text(id), .text(userId), projectId.map(SQLiteValue.text) ?? .null,
                .text(category.rawValue), .text(key), .text(cleanContent), .text(tagsJSON),
                .double(min(1.0, max(0.0, confidence))), .integer(Int64(nextVersion)),
                .text(hash), expiresAt.map(SQLiteValue.text) ?? .null, .text(now), .text(now)
            ]
        )

        try await database.execute(
            "INSERT INTO memories_fts (memory_id, category, key, content, tags) VALUES (?, ?, ?, ?, ?);",
            parameters: [.text(id), .text(category.rawValue), .text(key), .text(cleanContent), .text(tags.joined(separator: " "))]
        )

        try await database.execute(
            "INSERT INTO memory_sources (id, memory_id, source_type, source_reference, rationale, created_at) VALUES (?, ?, ?, ?, ?, ?);",
            parameters: [.text(UUID().uuidString), .text(id), .text(sourceType), .text(sourceReference), .text(rationale), .text(now)]
        )

        let vec = embedder.embed("\(key) \(cleanContent) \(tags.joined(separator: " "))")
        try await database.execute(
            "INSERT INTO embeddings (id, memory_id, model_id, dimensions, vector_blob, created_at) VALUES (?, ?, ?, ?, ?, ?);",
            parameters: [.text(UUID().uuidString), .text(id), .text(embedder.modelId), .integer(Int64(embedder.dimensions)), .blob(LocalTextEmbedder.encodeBlob(vec)), .text(now)]
        )

        return MemoryRecord(
            id: id, userId: userId, projectId: projectId, category: category,
            key: key, content: cleanContent, tags: tags, confidence: confidence,
            version: nextVersion, sourceRationale: rationale, expiresAt: expiresAt,
            createdAt: now, updatedAt: now
        )
    }

    /// Hybrid FTS5 lexical + local embedding semantic search with project isolation and expiration filtering.
    public func search(query: String, projectId: String? = nil, category: MemoryCategory? = nil, limit: Int = 10) async throws -> [MemorySearchHit] {
        let now = GlideClock.nowISO8601()
        var scores: [String: (score: Double, via: String)] = [:]

        // 1. FTS5 full-text search
        let sanitizedFTS = query
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .map { "\($0)*" }
            .joined(separator: " OR ")

        if !sanitizedFTS.isEmpty {
            let ftsRows = try await database.query(
                "SELECT memory_id, bm25(memories_fts) AS rank FROM memories_fts WHERE memories_fts MATCH ? ORDER BY rank LIMIT ?;",
                parameters: [.text(sanitizedFTS), .integer(Int64(limit * 3))]
            )
            for (idx, row) in ftsRows.enumerated() {
                if let memId = row["memory_id"]?.stringValue {
                    let rrf = 1.0 / Double(60 + idx + 1)
                    scores[memId] = (rrf * 1.5, "fts5")
                }
            }
        }

        // 2. Semantic cosine similarity over local embeddings
        let queryVec = embedder.embed(query)
        let embRows = try await database.query(
            """
            SELECT e.memory_id, e.vector_blob
            FROM embeddings e
            JOIN memories m ON m.id = e.memory_id
            WHERE m.is_deleted = 0
              AND (m.expires_at IS NULL OR m.expires_at > ?)
              AND (? = '' OR m.project_id = ? OR m.project_id IS NULL);
            """,
            parameters: [.text(now), .text(projectId ?? ""), .text(projectId ?? "")]
        )

        var semanticRanked: [(String, Double)] = []
        for row in embRows {
            if let memId = row["memory_id"]?.stringValue, let blob = row["vector_blob"]?.dataValue {
                let vec = LocalTextEmbedder.decodeBlob(blob)
                let sim = LocalTextEmbedder.cosineSimilarity(queryVec, vec)
                if sim > 0.05 {
                    semanticRanked.append((memId, sim))
                }
            }
        }
        semanticRanked.sort { $0.1 > $1.1 }
        for (idx, pair) in semanticRanked.prefix(limit * 3).enumerated() {
            let rrf = (1.0 / Double(60 + idx + 1)) + pair.1 * 0.25
            if let existing = scores[pair.0] {
                scores[pair.0] = (existing.score + rrf, "hybrid_fts5_semantic")
            } else {
                scores[pair.0] = (rrf, "semantic")
            }
        }

        // 3. Hydrate and apply exact project/category isolation
        var hits: [MemorySearchHit] = []
        let sortedIds = scores.sorted { $0.value.score > $1.value.score }.prefix(limit * 2)
        for (memId, meta) in sortedIds {
            if let record = try await fetchMemory(id: memId) {
                if let exp = record.expiresAt, exp <= now { continue }
                if let filterProj = projectId {
                    if let recProj = record.projectId, recProj != filterProj { continue }
                } else {
                    // When searching globally without a projectId, exclude project-isolated memories
                    if record.projectId != nil { continue }
                }
                if let filterCat = category, record.category != filterCat { continue }
                hits.append(MemorySearchHit(record: record, score: meta.score, matchedVia: meta.via))
                if hits.count >= limit { break }
            }
        }
        return hits
    }

    public func fetchMemory(id: String) async throws -> MemoryRecord? {
        let rows = try await database.query(
            """
            SELECT m.*, IFNULL(s.rationale, '') AS source_rationale
            FROM memories m
            LEFT JOIN memory_sources s ON s.memory_id = m.id
            WHERE m.id = ? AND m.is_deleted = 0
            LIMIT 1;
            """,
            parameters: [.text(id)]
        )
        guard let row = rows.first else { return nil }
        return decodeRecord(row)
    }

    public func listMemories(projectId: String? = nil) async throws -> [MemoryRecord] {
        let rows: [SQLiteRow]
        if let projectId {
            rows = try await database.query(
                """
                SELECT m.*, IFNULL(s.rationale, '') AS source_rationale
                FROM memories m LEFT JOIN memory_sources s ON s.memory_id = m.id
                WHERE m.project_id = ? AND m.is_deleted = 0 ORDER BY m.updated_at DESC;
                """,
                parameters: [.text(projectId)]
            )
        } else {
            rows = try await database.query(
                """
                SELECT m.*, IFNULL(s.rationale, '') AS source_rationale
                FROM memories m LEFT JOIN memory_sources s ON s.memory_id = m.id
                WHERE m.is_deleted = 0 ORDER BY m.updated_at DESC;
                """
            )
        }
        return rows.compactMap(decodeRecord)
    }

    public func deleteMemory(id: String) async throws {
        try await database.execute("UPDATE memories SET is_deleted = 1, updated_at = ? WHERE id = ?;", parameters: [.text(GlideClock.nowISO8601()), .text(id)])
        try await database.execute("DELETE FROM memories_fts WHERE memory_id = ?;", parameters: [.text(id)])
        try await database.execute("DELETE FROM embeddings WHERE memory_id = ?;", parameters: [.text(id)])
    }

    public func clearProject(projectId: String) async throws {
        let rows = try await database.query("SELECT id FROM memories WHERE project_id = ?;", parameters: [.text(projectId)])
        for r in rows {
            if let id = r["id"]?.stringValue {
                try await deleteMemory(id: id)
            }
        }
    }

    public func exportJSON() async throws -> Data {
        let all = try await listMemories()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(all)
    }

    public func importJSON(_ data: Data) async throws -> Int {
        let records = try JSONDecoder().decode([MemoryRecord].self, from: data)
        var imported = 0
        for rec in records {
            _ = try await remember(
                category: rec.category,
                key: rec.key,
                content: rec.content,
                tags: rec.tags,
                projectId: rec.projectId,
                confidence: rec.confidence,
                sourceType: "import",
                sourceReference: rec.id,
                rationale: rec.sourceRationale,
                expiresAt: rec.expiresAt
            )
            imported += 1
        }
        return imported
    }

    private func decodeRecord(_ row: SQLiteRow) -> MemoryRecord? {
        guard let id = row["id"]?.stringValue,
              let userId = row["user_id"]?.stringValue,
              let catStr = row["category"]?.stringValue,
              let category = MemoryCategory(rawValue: catStr),
              let key = row["key"]?.stringValue,
              let content = row["content"]?.stringValue else {
            return nil
        }
        let tagsJSON = row["tags_json"]?.stringValue ?? "[]"
        let tags = (try? JSONDecoder().decode([String].self, from: Data(tagsJSON.utf8))) ?? []
        return MemoryRecord(
            id: id,
            userId: userId,
            projectId: row["project_id"]?.stringValue,
            category: category,
            key: key,
            content: content,
            tags: tags,
            confidence: row["confidence"]?.doubleValue ?? 1.0,
            version: Int(row["version"]?.intValue ?? 1),
            sourceRationale: row["source_rationale"]?.stringValue ?? "",
            expiresAt: row["expires_at"]?.stringValue,
            createdAt: row["created_at"]?.stringValue ?? "",
            updatedAt: row["updated_at"]?.stringValue ?? ""
        )
    }

    private func fnvHash(_ text: String) -> String {
        var hash: UInt64 = 14695981039346656037
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return String(format: "%016llx", hash)
    }
}
