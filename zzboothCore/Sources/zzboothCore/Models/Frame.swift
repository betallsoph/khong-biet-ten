import Foundation
import SwiftData

@Model
public final class Frame {
    public var id: UUID
    public var sessionId: UUID
    public var capturedAt: Date
    public var rawPath: String
    public var thumbnailPath: String
    public var faceCount: Int
    public var faceQualityScore: Float
    public var appliedFilterId: String

    public init(
        id: UUID = UUID(),
        sessionId: UUID,
        capturedAt: Date = .now,
        rawPath: String,
        thumbnailPath: String,
        faceCount: Int = 0,
        faceQualityScore: Float = 0,
        appliedFilterId: String = ""
    ) {
        self.id = id
        self.sessionId = sessionId
        self.capturedAt = capturedAt
        self.rawPath = rawPath
        self.thumbnailPath = thumbnailPath
        self.faceCount = faceCount
        self.faceQualityScore = faceQualityScore
        self.appliedFilterId = appliedFilterId
    }
}
