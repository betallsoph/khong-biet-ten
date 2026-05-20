import Foundation
import Observation
import QuartzCore

@Observable
public final class GestureRecognizer {
    public enum Trigger: Sendable {
        case primary    // peace sign — shutter
        case alternate  // thumbs up — altShutter (selfie mode etc.)
    }

    /// Required continuous hold duration before firing trigger.
    public var holdDuration: TimeInterval = 1.5

    /// Cooldown after a trigger fires; subsequent triggers ignored within this window.
    public var lockoutDuration: TimeInterval = 3.0

    /// User-facing progress 0...1 for the current gesture hold. Drives UI progress ring.
    public private(set) var currentProgress: Double = 0
    public private(set) var currentGesture: HandGesture?

    public var onTrigger: ((Trigger) -> Void)?

    @ObservationIgnored
    private var holdStart: TimeInterval?
    @ObservationIgnored
    private var lockedUntil: TimeInterval = 0

    public init() {}

    /// Called by `VisionPipeline` after each frame's results are computed.
    public func observe(hands: [HandResult]) {
        let now = CACurrentMediaTime()
        let activeGesture = hands.lazy.compactMap { $0.gesture }.first

        if now < lockedUntil {
            currentProgress = 0
            currentGesture = nil
            holdStart = nil
            return
        }

        if activeGesture != currentGesture {
            currentGesture = activeGesture
            holdStart = activeGesture == nil ? nil : now
            currentProgress = 0
            return
        }

        guard let gesture = activeGesture, let start = holdStart else {
            currentProgress = 0
            return
        }

        let elapsed = now - start
        currentProgress = min(1, elapsed / holdDuration)

        if elapsed >= holdDuration {
            let trigger: Trigger = gesture == .thumbsUp ? .alternate : .primary
            onTrigger?(trigger)
            lockedUntil = now + lockoutDuration
            holdStart = nil
            currentGesture = nil
            currentProgress = 0
        }
    }

    public func reset() {
        holdStart = nil
        lockedUntil = 0
        currentProgress = 0
        currentGesture = nil
    }
}
