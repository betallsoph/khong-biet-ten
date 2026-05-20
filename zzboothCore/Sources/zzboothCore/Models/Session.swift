import Foundation
import SwiftData

public enum SessionPhase: String, Codable, CaseIterable, Sendable {
    case idle
    case greeting
    case capturing
    case reviewing
    case printing
    case completed
}

public enum CustomerType: String, Codable, CaseIterable, Sendable {
    case walkIn
    case reservation
    case group
    case vip
}

@Model
public final class Session {
    public var id: UUID
    public var createdAt: Date
    public var phase: SessionPhase
    public var customerType: CustomerType

    public init(
        id: UUID = UUID(),
        createdAt: Date = .now,
        phase: SessionPhase = .idle,
        customerType: CustomerType = .walkIn
    ) {
        self.id = id
        self.createdAt = createdAt
        self.phase = phase
        self.customerType = customerType
    }
}
