import CoreVideo
import Foundation
import Observation
import QuartzCore
import Vision

public enum HandGesture: String, Sendable, Hashable {
    case peaceSign
    case thumbsUp
    case heart
}

public nonisolated struct FaceResult: Sendable, Identifiable {
    public let id: UUID
    public let boundingBox: CGRect
    public let landmarks: [CGPoint]
    public let captureQuality: Float?

    public init(id: UUID = UUID(), boundingBox: CGRect, landmarks: [CGPoint], captureQuality: Float?) {
        self.id = id
        self.boundingBox = boundingBox
        self.landmarks = landmarks
        self.captureQuality = captureQuality
    }
}

public nonisolated struct HandResult: Sendable, Identifiable {
    public let id: UUID
    public let boundingBox: CGRect
    public let gesture: HandGesture?

    public init(id: UUID = UUID(), boundingBox: CGRect, gesture: HandGesture?) {
        self.id = id
        self.boundingBox = boundingBox
        self.gesture = gesture
    }
}

public nonisolated struct VisionResults: Sendable {
    public let faces: [FaceResult]
    public let hands: [HandResult]
    public let avgQuality: Float
}

@Observable
public final class VisionPipeline {
    public private(set) var faces: [FaceResult] = []
    public private(set) var hands: [HandResult] = []
    public private(set) var avgQuality: Float = 0
    public private(set) var isProcessing: Bool = false

    /// Maximum hands to detect per frame. Default 4.
    public var maxHands: Int = 4

    @ObservationIgnored
    public let gestureRecognizer = GestureRecognizer()

    public init() {}

    /// Throttled entry point. Skips frame if previous request still in flight so the
    /// Vision pipeline never blocks the preview path.
    public func process(_ pixelBuffer: CVPixelBuffer) async {
        if isProcessing { return }
        isProcessing = true
        defer { isProcessing = false }

        let wrapped = UncheckedPixelBuffer(buffer: pixelBuffer)
        let maxHands = self.maxHands
        let results = await Task.detached(priority: .userInitiated) { () -> VisionResults in
            VisionPipeline.runVision(pixelBuffer: wrapped.buffer, maxHands: maxHands)
        }.value

        faces = results.faces
        hands = results.hands
        avgQuality = results.avgQuality
        gestureRecognizer.observe(hands: results.hands)
    }

    // MARK: - Background Vision work

    nonisolated static func runVision(pixelBuffer: CVPixelBuffer, maxHands: Int) -> VisionResults {
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, options: [:])

        let faceRequest = VNDetectFaceLandmarksRequest()
        let handRequest = VNDetectHumanHandPoseRequest()
        handRequest.maximumHandCount = maxHands

        do {
            try handler.perform([faceRequest, handRequest])
        } catch {
            return VisionResults(faces: [], hands: [], avgQuality: 0)
        }

        let faceObservations = (faceRequest.results ?? [])
        let handObservations = (handRequest.results ?? [])

        var faceResults: [FaceResult] = []
        var avgQuality: Float = 0

        if !faceObservations.isEmpty {
            let qualityRequest = VNDetectFaceCaptureQualityRequest()
            qualityRequest.inputFaceObservations = faceObservations
            try? handler.perform([qualityRequest])
            let scored = qualityRequest.results ?? faceObservations

            var qualitySum: Float = 0
            var qualityCount: Int = 0
            for obs in scored {
                let quality = obs.faceCaptureQuality
                let landmarks = Self.extractLandmarks(obs)
                faceResults.append(FaceResult(
                    boundingBox: obs.boundingBox,
                    landmarks: landmarks,
                    captureQuality: quality
                ))
                if let q = quality {
                    qualitySum += q
                    qualityCount += 1
                }
            }
            if qualityCount > 0 {
                avgQuality = qualitySum / Float(qualityCount)
            }
        }

        // Hand gestures
        let handsWithPoints = handObservations.compactMap { obs -> (VNHumanHandPoseObservation, [VNHumanHandPoseObservation.JointName: VNRecognizedPoint])? in
            guard let points = try? obs.recognizedPoints(.all) else { return nil }
            return (obs, points)
        }

        // Two-hand heart check
        let heart = Self.detectTwoHandHeart(handsWithPoints.map { $0.1 })

        var handResults: [HandResult] = []
        for (idx, (_, points)) in handsWithPoints.enumerated() {
            let gesture: HandGesture?
            if heart && idx < 2 {
                gesture = .heart
            } else if Self.isPeaceSign(points) {
                gesture = .peaceSign
            } else if Self.isThumbsUp(points) {
                gesture = .thumbsUp
            } else {
                gesture = nil
            }
            handResults.append(HandResult(
                boundingBox: Self.handBoundingBox(points: points) ?? .zero,
                gesture: gesture
            ))
        }

        return VisionResults(faces: faceResults, hands: handResults, avgQuality: avgQuality)
    }

    // MARK: - Helpers

    nonisolated private static func extractLandmarks(_ obs: VNFaceObservation) -> [CGPoint] {
        guard let landmarks = obs.landmarks else { return [] }
        var points: [CGPoint] = []
        let regions: [VNFaceLandmarkRegion2D?] = [
            landmarks.faceContour,
            landmarks.leftEye, landmarks.rightEye,
            landmarks.leftEyebrow, landmarks.rightEyebrow,
            landmarks.nose, landmarks.noseCrest, landmarks.medianLine,
            landmarks.outerLips, landmarks.innerLips,
            landmarks.leftPupil, landmarks.rightPupil,
        ]
        for region in regions {
            if let region {
                points.append(contentsOf: region.normalizedPoints)
            }
        }
        return points
    }

    nonisolated private static func handBoundingBox(
        points: [VNHumanHandPoseObservation.JointName: VNRecognizedPoint]
    ) -> CGRect? {
        let confident = points.values.filter { $0.confidence > 0.3 }
        guard !confident.isEmpty else { return nil }
        let xs = confident.map { $0.location.x }
        let ys = confident.map { $0.location.y }
        guard let minX = xs.min(), let maxX = xs.max(),
              let minY = ys.min(), let maxY = ys.max() else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    nonisolated private static func isPeaceSign(
        _ points: [VNHumanHandPoseObservation.JointName: VNRecognizedPoint]
    ) -> Bool {
        guard let wrist = points[.wrist],
              let indexTip = points[.indexTip],
              let middleTip = points[.middleTip],
              let ringTip = points[.ringTip],
              let littleTip = points[.littleTip],
              wrist.confidence > 0.3,
              indexTip.confidence > 0.3,
              middleTip.confidence > 0.3 else {
            return false
        }
        let indexDist = distance(wrist.location, indexTip.location)
        let middleDist = distance(wrist.location, middleTip.location)
        let ringDist = distance(wrist.location, ringTip.location)
        let littleDist = distance(wrist.location, littleTip.location)
        let indexMiddleGap = distance(indexTip.location, middleTip.location)

        // Index + middle extended, ring + little curled, V-gap between index/middle.
        return indexDist > ringDist * 1.4
            && middleDist > littleDist * 1.4
            && indexMiddleGap > 0.04
    }

    nonisolated private static func isThumbsUp(
        _ points: [VNHumanHandPoseObservation.JointName: VNRecognizedPoint]
    ) -> Bool {
        guard let thumbTip = points[.thumbTip],
              let thumbCMC = points[.thumbCMC],
              let indexTip = points[.indexTip],
              let middleTip = points[.middleTip],
              thumbTip.confidence > 0.3,
              thumbCMC.confidence > 0.3 else {
            return false
        }
        let thumbUp = thumbTip.location.y > thumbCMC.location.y + 0.08
        let indexCurled = indexTip.location.y < thumbTip.location.y
        let middleCurled = middleTip.location.y < thumbTip.location.y
        return thumbUp && indexCurled && middleCurled
    }

    nonisolated private static func detectTwoHandHeart(
        _ hands: [[VNHumanHandPoseObservation.JointName: VNRecognizedPoint]]
    ) -> Bool {
        guard hands.count >= 2,
              let thumb1 = hands[0][.thumbTip], let thumb2 = hands[1][.thumbTip],
              let index1 = hands[0][.indexTip], let index2 = hands[1][.indexTip] else {
            return false
        }
        let thumbDist = distance(thumb1.location, thumb2.location)
        let indexDist = distance(index1.location, index2.location)
        return thumbDist < 0.10 && indexDist < 0.15
    }

    nonisolated private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = a.x - b.x
        let dy = a.y - b.y
        return (dx * dx + dy * dy).squareRoot()
    }
}
