import CoreImage
import CoreImage.CIFilterBuiltins
import CoreVideo
import Foundation
import ImageIO
import Observation

public struct FilterPreset: Identifiable, Hashable, Sendable {
    public let id: String
    public let displayName: String
}

public struct ProcessedPhoto: Sendable {
    public let heicData: Data
    public let thumbnailData: Data
}

@Observable
public final class FilterPipeline {
    public static let presets: [FilterPreset] = [
        FilterPreset(id: "none", displayName: "Gốc"),
        FilterPreset(id: "cinestill800t", displayName: "Cinestill 800T Đà Lạt"),
        FilterPreset(id: "portraHighland", displayName: "Portra Highland"),
        FilterPreset(id: "mistDalat", displayName: "Mist Đà Lạt"),
    ]

    public enum PipelineError: Error, Sendable {
        case invalidInput
        case encodingFailed
    }

    public private(set) var currentFilterId: String = "none"

    /// Refresh grain seed every N apply() calls. Set 0 to disable rotation (stable grain).
    public var grainRefreshRate: Int = 6

    @ObservationIgnored
    private var grainSeed: Float = Float.random(in: 0..<1024)
    @ObservationIgnored
    private var applyCounter: Int = 0

    @ObservationIgnored
    private let filmGrainKernel: CIColorKernel?
    @ObservationIgnored
    private let halationMaskKernel: CIColorKernel?

    public init() {
        let kernels = Self.loadKernels()
        self.filmGrainKernel = kernels.grain
        self.halationMaskKernel = kernels.halation
    }

    public var filterChain: [String] {
        switch currentFilterId {
        case "cinestill800t":
            return ["CIPhotoEffectChrome", "CIColorControls", "CITemperatureAndTint", "Halation", "FilmGrain"]
        case "portraHighland":
            return ["CIPhotoEffectInstant", "CIColorControls"]
        case "mistDalat":
            return ["CIGaussianBlur", "CIVignette", "CITemperatureAndTint"]
        default:
            return []
        }
    }

    public func setFilter(id: String) {
        guard Self.presets.contains(where: { $0.id == id }) else { return }
        currentFilterId = id
    }

    /// Re-roll grain seed and reset rotation counter. Call when entering a new session
    /// or when user wants fresh grain pattern.
    public func resetGrainSeed() {
        grainSeed = Float.random(in: 0..<1024)
        applyCounter = 0
    }

    public func apply(to input: CIImage) -> CIImage {
        applyCounter &+= 1
        if grainRefreshRate > 0, applyCounter % grainRefreshRate == 0 {
            grainSeed = Float.random(in: 0..<1024)
        }
        return apply(filterId: currentFilterId, to: input)
    }

    public func apply(filterId: String, to input: CIImage) -> CIImage {
        switch filterId {
        case "cinestill800t":
            return applyCinestill(input)
        case "portraHighland":
            return applyPortra(input)
        case "mistDalat":
            return applyMist(input)
        default:
            return input
        }
    }

    /// Apply filter to a raw `CVPixelBuffer` and return HEIC + thumbnail JPEG, both encoded once.
    /// Filter applied directly to CIImage backed by pixel buffer — no decode roundtrip.
    public func process(
        pixelBuffer: CVPixelBuffer,
        thumbnailMaxPixelSize: CGFloat = 512
    ) throws -> ProcessedPhoto {
        let source = CIImage(cvPixelBuffer: pixelBuffer)
        let extent = source.extent
        let filtered = apply(to: source).cropped(to: extent)

        let heicData = try Self.encodeHEIC(filtered, extent: extent)

        let scale = min(thumbnailMaxPixelSize / extent.width, thumbnailMaxPixelSize / extent.height)
        let thumbCI = filtered.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let thumbExtent = thumbCI.extent
        let thumbnailData = try Self.encodeJPEG(thumbCI.cropped(to: thumbExtent), extent: thumbExtent)

        return ProcessedPhoto(heicData: heicData, thumbnailData: thumbnailData)
    }

    // MARK: - Filter chains

    private func applyCinestill(_ input: CIImage) -> CIImage {
        var img = input

        let chrome = CIFilter.photoEffectChrome()
        chrome.inputImage = img
        if let o = chrome.outputImage { img = o }

        let cc = CIFilter.colorControls()
        cc.inputImage = img
        cc.saturation = 0.85
        cc.brightness = 0.02
        cc.contrast = 1.0
        if let o = cc.outputImage { img = o }

        let tt = CIFilter.temperatureAndTint()
        tt.inputImage = img
        tt.neutral = CIVector(x: 4500, y: 0)
        tt.targetNeutral = CIVector(x: 6500, y: 0)
        if let o = tt.outputImage { img = o }

        img = applyHalation(img)
        img = applyFilmGrain(img, intensity: 0.08)

        return img.cropped(to: input.extent)
    }

    private func applyPortra(_ input: CIImage) -> CIImage {
        var img = input

        let instant = CIFilter.photoEffectInstant()
        instant.inputImage = img
        if let o = instant.outputImage { img = o }

        let cc = CIFilter.colorControls()
        cc.inputImage = img
        cc.saturation = 0.9
        cc.contrast = 1.05
        if let o = cc.outputImage { img = o }

        return img.cropped(to: input.extent)
    }

    private func applyMist(_ input: CIImage) -> CIImage {
        let clamped = input.clampedToExtent()

        let blur = CIFilter.gaussianBlur()
        blur.inputImage = clamped
        blur.radius = 1.5
        var img = blur.outputImage?.cropped(to: input.extent) ?? input

        let vignette = CIFilter.vignette()
        vignette.inputImage = img
        vignette.intensity = 0.6
        vignette.radius = 1.5
        if let o = vignette.outputImage { img = o }

        let tt = CIFilter.temperatureAndTint()
        tt.inputImage = img
        tt.neutral = CIVector(x: 7500, y: 0)
        tt.targetNeutral = CIVector(x: 6500, y: -5)
        if let o = tt.outputImage { img = o }

        return img.cropped(to: input.extent)
    }

    private func applyHalation(_ input: CIImage) -> CIImage {
        guard let kernel = halationMaskKernel else { return input }
        guard let maskWarm = kernel.apply(extent: input.extent, arguments: [input]) else {
            return input
        }

        let blur = CIFilter.gaussianBlur()
        blur.inputImage = maskWarm.clampedToExtent()
        blur.radius = 5
        guard let blurred = blur.outputImage?.cropped(to: input.extent) else {
            return input
        }

        let composite = CIFilter.additionCompositing()
        composite.inputImage = blurred
        composite.backgroundImage = input
        return composite.outputImage ?? input
    }

    private func applyFilmGrain(_ input: CIImage, intensity: Float) -> CIImage {
        guard let kernel = filmGrainKernel else { return input }
        return kernel.apply(extent: input.extent, arguments: [input, intensity, grainSeed]) ?? input
    }

    // MARK: - Kernel loading

    nonisolated private static func loadKernels() -> (grain: CIColorKernel?, halation: CIColorKernel?) {
        guard let url = Bundle.module.url(forResource: "default", withExtension: "metallib"),
              let data = try? Data(contentsOf: url) else {
            return (nil, nil)
        }
        let grain = try? CIColorKernel(functionName: "filmGrain", fromMetalLibraryData: data)
        let halation = try? CIColorKernel(functionName: "halationMask", fromMetalLibraryData: data)
        return (grain, halation)
    }

    // MARK: - Encoding (uses captureContext, no caching)

    nonisolated private static func encodeHEIC(_ image: CIImage, extent: CGRect) throws -> Data {
        let context = SharedMetalContext.captureContext
        let colorSpace = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        guard let data = context.heifRepresentation(
            of: image,
            format: .RGBA8,
            colorSpace: colorSpace,
            options: [:]
        ) else {
            throw PipelineError.encodingFailed
        }
        return data
    }

    nonisolated private static func encodeJPEG(_ image: CIImage, extent: CGRect) throws -> Data {
        let context = SharedMetalContext.captureContext
        let colorSpace = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        let qualityKey = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        guard let data = context.jpegRepresentation(
            of: image,
            colorSpace: colorSpace,
            options: [qualityKey: 0.85]
        ) else {
            throw PipelineError.encodingFailed
        }
        return data
    }
}
