import Foundation
import SwiftData

public enum PrintSize: String, Codable, CaseIterable, Sendable {
    case photo4x6
    case strip4cut
    case photo6x8
}

@Model
public final class PrintOrder {
    public var id: UUID
    public var frameId: UUID
    public var size: PrintSize
    public var copies: Int

    public init(
        id: UUID = UUID(),
        frameId: UUID,
        size: PrintSize,
        copies: Int = 1
    ) {
        self.id = id
        self.frameId = frameId
        self.size = size
        self.copies = copies
    }
}
