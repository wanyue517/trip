import Foundation
import SwiftData

enum TripLocalSchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] {
        [LocalTripSnapshot.self, LocalDraft.self, LocalMutation.self, LocalUploadTask.self, LocalJobCursor.self]
    }
}

enum TripLocalMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [TripLocalSchemaV1.self] }
    static var stages: [MigrationStage] { [] }
}

@MainActor
enum TripLocalStore {
    static func open() throws -> ModelContainer {
        let schema = Schema(versionedSchema: TripLocalSchemaV1.self)
        return try ModelContainer(for: schema, migrationPlan: TripLocalMigrationPlan.self)
    }
}

@Model
final class LocalTripSnapshot {
    var ownerID: String
    var tripID: String
    var revision: Int
    var payload: Data
    var updatedAt: Date

    init(ownerID: String, tripID: String, revision: Int, payload: Data, updatedAt: Date = .now) {
        self.ownerID = ownerID
        self.tripID = tripID
        self.revision = revision
        self.payload = payload
        self.updatedAt = updatedAt
    }
}

@Model
final class LocalDraft {
    var ownerID: String
    var draftID: UUID
    var payload: Data
    var updatedAt: Date

    init(ownerID: String, draftID: UUID, payload: Data, updatedAt: Date = .now) {
        self.ownerID = ownerID
        self.draftID = draftID
        self.payload = payload
        self.updatedAt = updatedAt
    }
}

@Model
final class LocalMutation {
    var ownerID: String
    var operationID: UUID
    var payload: Data
    var updatedAt: Date

    init(ownerID: String, operationID: UUID, payload: Data, updatedAt: Date = .now) {
        self.ownerID = ownerID
        self.operationID = operationID
        self.payload = payload
        self.updatedAt = updatedAt
    }
}

@Model
final class LocalUploadTask {
    var ownerID: String
    var uploadID: UUID
    var filePath: String
    var updatedAt: Date

    init(ownerID: String, uploadID: UUID, filePath: String, updatedAt: Date = .now) {
        self.ownerID = ownerID
        self.uploadID = uploadID
        self.filePath = filePath
        self.updatedAt = updatedAt
    }
}

@Model
final class LocalJobCursor {
    var ownerID: String
    var jobID: String
    var sequence: Int
    var updatedAt: Date

    init(ownerID: String, jobID: String, sequence: Int, updatedAt: Date = .now) {
        self.ownerID = ownerID
        self.jobID = jobID
        self.sequence = sequence
        self.updatedAt = updatedAt
    }
}
