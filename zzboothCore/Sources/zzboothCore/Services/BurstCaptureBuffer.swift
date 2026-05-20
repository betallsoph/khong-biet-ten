import CoreVideo
import Foundation
import QuartzCore
import Vision

/// Circular buffer of the most recent N video frames (default 8). When the user
/// triggers burst capture, every buffered frame is scored via
/// `VNDetectFaceCaptureQualityRequest` in parallel and the highest-scoring frame is
/// marked as `primary`.
///
/// Burst mode pulls from the live video output (not `AVCapturePhotoOutput`) because
/// the photo output is rate-limited (~100ms/shot) — firing 8 captures in 400ms is
/// not reliably achievable. Trade-off: lower resolution than single-shot photo
/// capture, but acceptable for photo-booth UX.
public final class BurstCaptureBuffer: @unchecked Sendable {
    public struct Snapshot: @unchecked Sendable, Identifiable {
        public let id: UUID
        public let pixelBuffer: CVPixelBuffer
        public let timestamp: TimeInterval
        public var qualityScore: Float
        public var isPrimary: Bool

        public init(
            id: UUID = UUID(),
            pixelBuffer: CVPixelBuffer,
            timestamp: TimeInterval,
            qualityScore: Float = 0,
            isPrimary: Bool = false
        ) {
            self.id = id
            self.pixelBuffer = pixelBuffer
            self.timestamp = timestamp
            self.qualityScore = qualityScore
            self.isPrimary = isPrimary
        }
    }

    public let capacity: Int
    private let lock = NSLock()
    private var ring: [Snapshot] = []

    public init(capacity: Int = 8) {
        self.capacity = capacity
        ring.reserveCapacity(capacity)
    }

    public func record(pixelBuffer: CVPixelBuffer, timestamp: TimeInterval) {
        let snapshot = Snapshot(pixelBuffer: pixelBuffer, timestamp: timestamp)
        lock.withLock {
            if ring.count >= capacity {
                ring.removeFirst()
            }
            ring.append(snapshot)
        }
    }

    public func current() -> [Snapshot] {
        lock.withLock { ring }
    }

    public func clear() {
        lock.withLock { ring.removeAll(keepingCapacity: true) }
    }

    /// Snapshot the current buffer, score all frames in parallel, mark the
    /// highest-scoring frame as `isPrimary`. Returns all snapshots so the caller
    /// can save them all (per spec: "Save tất cả 8 frame...mark frame top score là primary").
    public func captureBurst() async -> [Snapshot] {
        var snapshots = current()
        guard !snapshots.isEmpty else { return [] }

        await withTaskGroup(of: (Int, Float).self) { group in
            for (idx, snap) in snapshots.enumerated() {
                let wrapped = UncheckedPixelBuffer(buffer: snap.pixelBuffer)
                group.addTask(priority: .userInitiated) {
                    let score = Self.scoreQuality(pixelBuffer: wrapped.buffer)
                    return (idx, score)
                }
            }
            for await (idx, score) in group {
                snapshots[idx].qualityScore = score
            }
        }

        if let primaryIdx = snapshots.indices.max(by: { snapshots[$0].qualityScore < snapshots[$1].qualityScore }) {
            snapshots[primaryIdx].isPrimary = true
        }

        return snapshots
    }

    nonisolated private static func scoreQuality(pixelBuffer: CVPixelBuffer) -> Float {
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, options: [:])
        let faceRequest = VNDetectFaceRectanglesRequest()
        do {
            try handler.perform([faceRequest])
        } catch {
            return 0
        }
        guard let faces = faceRequest.results, !faces.isEmpty else { return 0 }

        let qualityRequest = VNDetectFaceCaptureQualityRequest()
        qualityRequest.inputFaceObservations = faces
        do {
            try handler.perform([qualityRequest])
        } catch {
            return 0
        }
        let scored = qualityRequest.results ?? []
        let scores = scored.compactMap { $0.faceCaptureQuality }
        guard !scores.isEmpty else { return 0 }
        return scores.reduce(0, +) / Float(scores.count)
    }
}
