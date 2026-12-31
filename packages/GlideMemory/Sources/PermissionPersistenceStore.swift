import Foundation
import GlideCore
import GlideSecurity

/// Persists least-privilege PermissionManager grants and revocations into SQLite's `permissions` table
/// and hydrates them back on application restart so user permissions survive relaunches.
public actor PermissionPersistenceStore {
    private let database: SQLiteDatabase

    public init(database: SQLiteDatabase) {
        self.database = database
    }

    public func saveGrant(_ grant: PermissionGrant) async throws {
        let now = GlideClock.nowISO8601()
        try await database.execute(
            """
            INSERT INTO permissions (id, scope_type, scope_identifier, capability, decision, granted_by, expires_at, revoked_at, created_at, updated_at)
            VALUES (?, ?, ?, ?, ?, 'user', ?, ?, ?, ?)
            ON CONFLICT(scope_type, scope_identifier, capability)
            DO UPDATE SET decision=excluded.decision, expires_at=excluded.expires_at, revoked_at=excluded.revoked_at, updated_at=excluded.updated_at;
            """,
            parameters: [
                .text(grant.id),
                .text(grant.scopeType.rawValue),
                .text(grant.scopeIdentifier),
                .text(grant.capability),
                .text(grant.decision.rawValue),
                grant.expiresAt.map(SQLiteValue.text) ?? .null,
                grant.revokedAt.map(SQLiteValue.text) ?? .null,
                .text(now),
                .text(now),
            ]
        )
    }

    public func loadAllGrants() async throws -> [PermissionGrant] {
        let rows = try await database.query("SELECT * FROM permissions ORDER BY updated_at ASC;")
        return rows.compactMap { row in
            guard let id = row["id"]?.stringValue,
                  let scopeStr = row["scope_type"]?.stringValue,
                  let scopeType = PermissionScopeType(rawValue: scopeStr),
                  let scopeId = row["scope_identifier"]?.stringValue,
                  let capability = row["capability"]?.stringValue,
                  let decStr = row["decision"]?.stringValue,
                  let decision = PermissionDecision(rawValue: decStr) else {
                return nil
            }
            return PermissionGrant(
                id: id,
                scopeType: scopeType,
                scopeIdentifier: scopeId,
                capability: capability,
                decision: decision,
                expiresAt: row["expires_at"]?.stringValue,
                revokedAt: row["revoked_at"]?.stringValue
            )
        }
    }

    public func hydrate(into permissionManager: PermissionManager) async throws {
        let grants = try await loadAllGrants()
        for grant in grants where grant.isActive {
            await permissionManager.grant(grant)
        }
    }
}
