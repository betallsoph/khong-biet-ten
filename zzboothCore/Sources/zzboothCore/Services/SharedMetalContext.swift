import CoreImage
import Metal

public enum SharedMetalContext {
    nonisolated public static let device: MTLDevice? = MTLCreateSystemDefaultDevice()

    /// Cache intermediates ON. Use for live preview where filter graph repeats every frame.
    nonisolated public static let previewContext: CIContext = makeContext(cacheIntermediates: true)

    /// Cache intermediates OFF. Use for one-shot captures (HEIC + JPEG encode).
    nonisolated public static let captureContext: CIContext = makeContext(cacheIntermediates: false)

    /// Backward-compatible alias → previewContext.
    nonisolated public static var ciContext: CIContext { previewContext }

    nonisolated private static func makeContext(cacheIntermediates: Bool) -> CIContext {
        let options: [CIContextOption: Any] = [
            .cacheIntermediates: cacheIntermediates,
            .useSoftwareRenderer: false,
        ]
        if let device {
            return CIContext(mtlDevice: device, options: options)
        }
        return CIContext(options: options)
    }
}
