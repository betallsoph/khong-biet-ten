import Foundation

public struct PhotoStore: Sendable {
    public struct SavedPaths: Sendable {
        public let original: URL
        public let thumbnail: URL
    }

    public init() {}

    /// Persist a `CapturedPhoto` to `~/Library/Application Support/zzbooth/photos/{sessionId}/`.
    /// HEIC + thumbnail JPEG were already encoded once by `FilterPipeline.process`; this just writes bytes.
    public func save(
        captured: CapturedPhoto,
        sessionId: UUID,
        frameId: UUID
    ) async throws -> SavedPaths {
        try await save(
            heicData: captured.heicData,
            thumbnailData: captured.thumbnailData,
            sessionId: sessionId,
            frameId: frameId
        )
    }

    public func save(
        heicData: Data,
        thumbnailData: Data,
        sessionId: UUID,
        frameId: UUID
    ) async throws -> SavedPaths {
        try await Task.detached(priority: .userInitiated) {
            let directory = try Self.directory(for: sessionId)
            let originalURL = directory.appending(path: "\(frameId.uuidString).heic")
            let thumbnailURL = directory.appending(path: "\(frameId.uuidString).thumb.jpg")
            try heicData.write(to: originalURL, options: .atomic)
            try thumbnailData.write(to: thumbnailURL, options: .atomic)
            return SavedPaths(original: originalURL, thumbnail: thumbnailURL)
        }.value
    }

    nonisolated private static func directory(for sessionId: UUID) throws -> URL {
        let fileManager = FileManager.default
        let appSupport = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let root = appSupport
            .appending(path: "zzbooth", directoryHint: .isDirectory)
            .appending(path: "photos", directoryHint: .isDirectory)
            .appending(path: sessionId.uuidString, directoryHint: .isDirectory)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }
}
