import Foundation
import GRDB

/// One fast: from `startedAt` until `endedAt` (nil while it's running), aiming
/// for `targetMinutes`. Stored locally only — fasting never leaves the device.
public struct FastingSession: Identifiable, Codable, Sendable, Equatable {
    public var id: Int64?
    /// ISO-8601 instant the fast began. Editable ("I started at 8pm").
    public var startedAt: String
    public var targetMinutes: Int
    public var endedAt: String?
    public var createdAt: String

    enum CodingKeys: String, CodingKey {
        case id
        case startedAt = "started_at"
        case targetMinutes = "target_minutes"
        case endedAt = "ended_at"
        case createdAt = "created_at"
    }

    public init(id: Int64? = nil, startedAt: Date, targetMinutes: Int,
                endedAt: Date? = nil, createdAt: Date = Date()) {
        self.id = id
        self.startedAt = Self.iso(startedAt)
        self.targetMinutes = targetMinutes
        self.endedAt = endedAt.map(Self.iso)
        self.createdAt = Self.iso(createdAt)
    }

    public var startDate: Date { Self.parse(startedAt) ?? Date() }
    public var endDate: Date? { endedAt.flatMap(Self.parse) }
    public var isActive: Bool { endedAt == nil }
    public var targetSeconds: TimeInterval { TimeInterval(targetMinutes) * 60 }
    public var goalDate: Date { startDate.addingTimeInterval(targetSeconds) }

    /// Seconds fasted as of `now` (or as of the end, once ended).
    public func elapsed(now: Date = Date()) -> TimeInterval {
        max(0, (endDate ?? now).timeIntervalSince(startDate))
    }

    /// 0…1+ toward the goal (can exceed 1 when you keep going).
    public func progress(now: Date = Date()) -> Double {
        guard targetSeconds > 0 else { return 0 }
        return elapsed(now: now) / targetSeconds
    }

    public func reachedGoal(now: Date = Date()) -> Bool { elapsed(now: now) >= targetSeconds }

    static func iso(_ d: Date) -> String { ISO8601DateFormatter().string(from: d) }
    static func parse(_ s: String) -> Date? { ISO8601DateFormatter().date(from: s) }
}

extension FastingSession: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "fasting_session"

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}
