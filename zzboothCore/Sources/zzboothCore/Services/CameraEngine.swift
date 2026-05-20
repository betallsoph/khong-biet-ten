import AVFoundation
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import Observation
import os

public enum CameraError: Error, Sendable {
    case permissionDenied
    case noDeviceAvailable
    case configurationFailed(String)
    case captureFailed(String)
    case noPhotoData
}

/// Result of a single shutter press. `pixelBuffer` is the raw frame from the photo
/// output (useful for downstream Vision processing). `heicData` and `thumbnailData`
/// already have the active filter chain applied and were encoded exactly once.
public struct CapturedPhoto: @unchecked Sendable {
    public let pixelBuffer: CVPixelBuffer
    public let heicData: Data
    public let thumbnailData: Data
}

/// A live preview frame pushed by the video data output. Same `CVPixelBuffer` instance
/// is shared with the preview pipeline (no copy).
public nonisolated struct CapturedFrame: @unchecked Sendable {
    public let pixelBuffer: CVPixelBuffer
    public let timestamp: TimeInterval

    public init(pixelBuffer: CVPixelBuffer, timestamp: TimeInterval) {
        self.pixelBuffer = pixelBuffer
        self.timestamp = timestamp
    }
}

@Observable
public final class CameraEngine {
    public private(set) var availableDevices: [AVCaptureDevice] = []
    public private(set) var selectedDevice: AVCaptureDevice?
    public private(set) var isCapturing: Bool = false
    public private(set) var isSessionRunning: Bool = false
    public private(set) var permissionStatus: AVAuthorizationStatus

    @ObservationIgnored
    public nonisolated let frames: AsyncStream<CIImage>

    /// Raw `CVPixelBuffer` stream for downstream consumers (Vision, burst buffer).
    /// Same buffer instance as `frames` — no copy.
    @ObservationIgnored
    public nonisolated let pixelBuffers: AsyncStream<CapturedFrame>

    @ObservationIgnored
    nonisolated(unsafe) private let session = AVCaptureSession()
    @ObservationIgnored
    nonisolated(unsafe) private let photoOutput = AVCapturePhotoOutput()
    @ObservationIgnored
    nonisolated(unsafe) private let videoOutput = AVCaptureVideoDataOutput()
    @ObservationIgnored
    nonisolated private let sessionQueue = DispatchQueue(label: "zzbooth.camera.session", qos: .userInitiated)
    @ObservationIgnored
    nonisolated private let frameContinuation: AsyncStream<CIImage>.Continuation
    @ObservationIgnored
    nonisolated private let pixelBufferContinuation: AsyncStream<CapturedFrame>.Continuation
    @ObservationIgnored
    nonisolated private let frameReceiver: VideoFrameReceiver

    public init() {
        let (ciStream, ciCont) = AsyncStream<CIImage>.makeStream(bufferingPolicy: .bufferingNewest(2))
        let (pbStream, pbCont) = AsyncStream<CapturedFrame>.makeStream(bufferingPolicy: .bufferingNewest(2))
        self.frames = ciStream
        self.pixelBuffers = pbStream
        self.frameContinuation = ciCont
        self.pixelBufferContinuation = pbCont
        self.frameReceiver = VideoFrameReceiver(ciContinuation: ciCont, pbContinuation: pbCont)
        self.permissionStatus = AVCaptureDevice.authorizationStatus(for: .video)
    }

    // MARK: - Permission

    public func requestPermissionIfNeeded() async -> Bool {
        let current = AVCaptureDevice.authorizationStatus(for: .video)
        switch current {
        case .authorized:
            permissionStatus = .authorized
            return true
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            permissionStatus = granted ? .authorized : .denied
            return granted
        default:
            permissionStatus = current
            return false
        }
    }

    // MARK: - Devices

    public func refreshDevices() {
        let devices = CameraDeviceDiscovery.availableDevices()
        availableDevices = devices
        if let current = selectedDevice,
           devices.contains(where: { $0.uniqueID == current.uniqueID }) {
            return
        }
        selectedDevice = CameraDeviceDiscovery.defaultDevice()
    }

    // MARK: - Lifecycle

    public func configure() async throws {
        let granted = await requestPermissionIfNeeded()
        guard granted else { throw CameraError.permissionDenied }
        refreshDevices()
        guard let device = selectedDevice else { throw CameraError.noDeviceAvailable }
        try await applyConfiguration(deviceID: device.uniqueID)
    }

    public func start() async {
        await performStart()
        isSessionRunning = true
    }

    public func stop() async {
        await performStop()
        isSessionRunning = false
    }

    public func switchCamera(to device: AVCaptureDevice) async throws {
        try await switchCamera(toDeviceID: device.uniqueID)
    }

    /// Same as `switchCamera(to:)` but takes a Sendable `String` so callers can pass the
    /// device identifier through `@Sendable` closures (e.g. timeout helpers).
    public func switchCamera(toDeviceID deviceID: String) async throws {
        try await applyConfiguration(deviceID: deviceID)
        if let device = availableDevices.first(where: { $0.uniqueID == deviceID }) {
            selectedDevice = device
        }
    }

    /// Capture a photo as raw `CVPixelBuffer`, apply `pipeline` to it, encode HEIC and
    /// JPEG thumbnail exactly once each. Eliminates the decode/re-encode roundtrip of
    /// the previous HEIC-based capture path.
    public func capturePhoto(applying pipeline: FilterPipeline) async throws -> CapturedPhoto {
        isCapturing = true
        defer { isCapturing = false }
        let pixelBuffer = try await performCapturePixelBuffer()
        let processed = try pipeline.process(pixelBuffer: pixelBuffer)
        return CapturedPhoto(
            pixelBuffer: pixelBuffer,
            heicData: processed.heicData,
            thumbnailData: processed.thumbnailData
        )
    }

    /// Latest preview frame seen by the video data output. Safe to call from any thread.
    public nonisolated func latestPreviewImage() -> CIImage? {
        frameReceiver.latestImage()
    }

    // MARK: - Session-queue work (nonisolated)

    nonisolated private func performStart() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            sessionQueue.async {
                if !self.session.isRunning {
                    self.session.startRunning()
                }
                continuation.resume()
            }
        }
    }

    nonisolated private func performStop() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            sessionQueue.async {
                if self.session.isRunning {
                    self.session.stopRunning()
                }
                continuation.resume()
            }
        }
    }

    nonisolated private func applyConfiguration(deviceID: String) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            sessionQueue.async {
                self.performConfigure(deviceID: deviceID, continuation: continuation)
            }
        }
    }

    nonisolated private func performConfigure(
        deviceID: String,
        continuation: CheckedContinuation<Void, Error>
    ) {
        guard let device = AVCaptureDevice(uniqueID: deviceID) else {
            continuation.resume(throwing: CameraError.noDeviceAvailable)
            return
        }

        session.beginConfiguration()

        for input in session.inputs {
            session.removeInput(input)
        }

        do {
            let input = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(input) else {
                session.commitConfiguration()
                continuation.resume(throwing: CameraError.configurationFailed("Cannot add input"))
                return
            }
            session.addInput(input)
        } catch {
            session.commitConfiguration()
            continuation.resume(throwing: CameraError.configurationFailed(error.localizedDescription))
            return
        }

        if !session.outputs.contains(photoOutput) {
            guard session.canAddOutput(photoOutput) else {
                session.commitConfiguration()
                continuation.resume(throwing: CameraError.configurationFailed("Cannot add photo output"))
                return
            }
            session.addOutput(photoOutput)
        }

        if !session.outputs.contains(videoOutput) {
            guard session.canAddOutput(videoOutput) else {
                session.commitConfiguration()
                continuation.resume(throwing: CameraError.configurationFailed("Cannot add video output"))
                return
            }
            videoOutput.alwaysDiscardsLateVideoFrames = true
            videoOutput.videoSettings = [
                kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)
            ]
            videoOutput.setSampleBufferDelegate(frameReceiver, queue: sessionQueue)
            session.addOutput(videoOutput)
        }

        if session.canSetSessionPreset(.high) {
            session.sessionPreset = .high
        }

        session.commitConfiguration()
        continuation.resume()
    }

    nonisolated private func performCapturePixelBuffer() async throws -> CVPixelBuffer {
        let wrapped = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UncheckedPixelBuffer, Error>) in
            sessionQueue.async {
                let pixelFormat: OSType
                let available = self.photoOutput.availablePhotoPixelFormatTypes
                if available.contains(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange) {
                    pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
                } else if let first = available.first {
                    pixelFormat = first
                } else {
                    continuation.resume(throwing: CameraError.captureFailed("No supported pixel format"))
                    return
                }
                let settings = AVCapturePhotoSettings(format: [
                    kCVPixelBufferPixelFormatTypeKey as String: pixelFormat
                ])
                let coordinator = PhotoCaptureCoordinator { result in
                    continuation.resume(with: result)
                }
                self.photoOutput.capturePhoto(with: settings, delegate: coordinator)
            }
        }
        return wrapped.buffer
    }
}

// MARK: - Video frame delegate

nonisolated final class VideoFrameReceiver: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let ciContinuation: AsyncStream<CIImage>.Continuation
    private let pbContinuation: AsyncStream<CapturedFrame>.Continuation
    private let logger = Logger(subsystem: "com.tranthienan.zzbooth", category: "camera")
    private var frameCount: UInt64 = 0
    private let storageLock = NSLock()
    private var latestStoredImage: CIImage?

    init(
        ciContinuation: AsyncStream<CIImage>.Continuation,
        pbContinuation: AsyncStream<CapturedFrame>.Continuation
    ) {
        self.ciContinuation = ciContinuation
        self.pbContinuation = pbContinuation
        super.init()
    }

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let pixelBuffer = sampleBuffer.imageBuffer else { return }
        let image = CIImage(cvPixelBuffer: pixelBuffer)
        ciContinuation.yield(image)
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        pbContinuation.yield(CapturedFrame(pixelBuffer: pixelBuffer, timestamp: pts))
        storageLock.withLock { latestStoredImage = image }
        frameCount &+= 1
        if frameCount % 30 == 0 {
            logger.debug("Camera frame #\(self.frameCount, privacy: .public)")
        }
    }

    func latestImage() -> CIImage? {
        storageLock.withLock { latestStoredImage }
    }
}

// MARK: - Photo capture delegate

nonisolated struct UncheckedPixelBuffer: @unchecked Sendable {
    let buffer: CVPixelBuffer
}

nonisolated final class PhotoCaptureCoordinator: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    typealias Completion = @Sendable (Result<UncheckedPixelBuffer, Error>) -> Void

    private let completion: Completion
    private var didComplete = false
    private var selfRetain: PhotoCaptureCoordinator?

    init(completion: @escaping Completion) {
        self.completion = completion
        super.init()
        self.selfRetain = self
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingPhoto photo: AVCapturePhoto,
        error: (any Error)?
    ) {
        guard !didComplete else { return }
        didComplete = true
        defer { selfRetain = nil }
        if let error {
            completion(.failure(CameraError.captureFailed(error.localizedDescription)))
            return
        }
        guard let pixelBuffer = photo.pixelBuffer else {
            completion(.failure(CameraError.noPhotoData))
            return
        }
        completion(.success(UncheckedPixelBuffer(buffer: pixelBuffer)))
    }
}
