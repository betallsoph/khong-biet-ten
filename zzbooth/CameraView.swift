import SwiftUI
import AVFoundation
import CoreImage
import zzboothCore

struct CameraView: View {
    @State private var engine = CameraEngine()
    @State private var pipeline = FilterPipeline()
    @State private var vision = VisionPipeline()
    @State private var burstBuffer = BurstCaptureBuffer(capacity: 8)
    @State private var sessionId = UUID()
    @State private var errorMessage: String?
    @State private var lastSavedURL: URL?
    @State private var thumbnails: [String: NSImage] = [:]
    @State private var isSwitchingCamera: Bool = false

    @AppStorage("gestureCaptureEnabled") private var gestureCaptureEnabled: Bool = true
    @AppStorage("burstModeEnabled") private var burstModeEnabled: Bool = false

    private let photoStore = PhotoStore()
    private let switchTimeoutSeconds: Double = 10

    var body: some View {
        ZStack(alignment: .bottom) {
            ZStack(alignment: .topTrailing) {
                MetalCameraPreviewView(frames: engine.frames, pipeline: pipeline)
                    .ignoresSafeArea()
                    .background(.black)

                VisionOverlayView(
                    faces: vision.faces,
                    hands: vision.hands,
                    avgQuality: vision.avgQuality,
                    gestureProgress: vision.gestureRecognizer.currentProgress,
                    activeGesture: vision.gestureRecognizer.currentGesture
                )
                .allowsHitTesting(false)

                if engine.isCapturing {
                    Text("Đang chụp...")
                        .font(.callout)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.regularMaterial, in: .capsule)
                        .padding()
                }
            }
            .overlay {
                if isSwitchingCamera {
                    VStack(spacing: 14) {
                        ProgressView()
                            .controlSize(.large)
                        Text("Đang kết nối camera...")
                            .font(.callout)
                    }
                    .padding(.horizontal, 28)
                    .padding(.vertical, 20)
                    .background(.regularMaterial, in: .rect(cornerRadius: 16))
                }
            }

            FilterPickerView(
                presets: FilterPipeline.presets,
                thumbnails: thumbnails,
                selectedId: filterBinding
            )
            .padding(.bottom, 16)
            .padding(.horizontal, 12)
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Menu {
                    Toggle("Chế độ chụp tự động bằng gesture", isOn: $gestureCaptureEnabled)
                    Toggle("Best-of-burst", isOn: $burstModeEnabled)
                } label: {
                    Label("Cài đặt", systemImage: "gearshape")
                }

                Picker("Camera", selection: cameraSelectionBinding) {
                    ForEach(engine.availableDevices, id: \.uniqueID) { device in
                        Text(device.localizedName).tag(Optional(device.uniqueID))
                    }
                }
                .pickerStyle(.menu)
                .disabled(engine.availableDevices.isEmpty || isSwitchingCamera)

                Button {
                    Task { await capture() }
                } label: {
                    Label("Chụp", systemImage: "camera.fill")
                }
                .keyboardShortcut(.space, modifiers: [])
                .disabled(engine.isCapturing || !engine.isSessionRunning || isSwitchingCamera)
            }
        }
        .task {
            await bootstrap()
        }
        .task {
            await streamPixelBuffers()
        }
        .onAppear {
            vision.gestureRecognizer.onTrigger = { trigger in
                guard gestureCaptureEnabled else { return }
                guard trigger == .primary else { return }
                Task { await capture() }
            }
        }
        .alert("Lỗi camera", isPresented: errorAlertBinding) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var filterBinding: Binding<String> {
        Binding(
            get: { pipeline.currentFilterId },
            set: { pipeline.setFilter(id: $0) }
        )
    }

    private var cameraSelectionBinding: Binding<String?> {
        Binding(
            get: { engine.selectedDevice?.uniqueID },
            set: { newID in
                guard let newID,
                      let device = engine.availableDevices.first(where: { $0.uniqueID == newID }),
                      device.uniqueID != engine.selectedDevice?.uniqueID else { return }
                Task { await performSwitch(to: device) }
            }
        )
    }

    private var errorAlertBinding: Binding<Bool> {
        Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )
    }

    private func bootstrap() async {
        do {
            try await engine.configure()
            await engine.start()
            pipeline.resetGrainSeed()
            await generateThumbnails()
        } catch CameraError.permissionDenied {
            errorMessage = "Cần quyền camera trong System Settings → Privacy & Security → Camera."
        } catch CameraError.noDeviceAvailable {
            errorMessage = "Không tìm thấy camera nào."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Fan out raw pixel buffers to Vision (best-effort, throttled) and the burst buffer
    /// (always records). Shares the same pixel-buffer pool as the preview path.
    private func streamPixelBuffers() async {
        for await frame in engine.pixelBuffers {
            burstBuffer.record(pixelBuffer: frame.pixelBuffer, timestamp: frame.timestamp)
            await vision.process(frame.pixelBuffer)
        }
    }

    private func performSwitch(to device: AVCaptureDevice) async {
        let previousID = engine.selectedDevice?.uniqueID
        let targetID = device.uniqueID
        isSwitchingCamera = true
        defer { isSwitchingCamera = false }
        do {
            try await withTimeout(seconds: switchTimeoutSeconds) { [engine] in
                try await engine.switchCamera(toDeviceID: targetID)
            }
            pipeline.resetGrainSeed()
            burstBuffer.clear()
            vision.gestureRecognizer.reset()
            await generateThumbnails()
        } catch is TimeoutError {
            errorMessage = "Kết nối camera quá lâu, khôi phục camera trước."
            if let previousID {
                try? await engine.switchCamera(toDeviceID: previousID)
            }
        } catch {
            errorMessage = error.localizedDescription
            if let previousID {
                try? await engine.switchCamera(toDeviceID: previousID)
            }
        }
    }

    private func capture() async {
        if burstModeEnabled {
            await captureBurst()
        } else {
            await captureSingle()
        }
    }

    private func captureSingle() async {
        do {
            let captured = try await engine.capturePhoto(applying: pipeline)
            let paths = try await photoStore.save(
                captured: captured,
                sessionId: sessionId,
                frameId: UUID()
            )
            lastSavedURL = paths.original
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func captureBurst() async {
        let snapshots = await burstBuffer.captureBurst()
        guard !snapshots.isEmpty else {
            errorMessage = "Buffer trống. Đợi camera ổn định rồi thử lại."
            return
        }
        do {
            for snapshot in snapshots {
                let processed = try pipeline.process(pixelBuffer: snapshot.pixelBuffer)
                let frameId = UUID()
                _ = try await photoStore.save(
                    heicData: processed.heicData,
                    thumbnailData: processed.thumbnailData,
                    sessionId: sessionId,
                    frameId: frameId
                )
                if snapshot.isPrimary {
                    lastSavedURL = try await markPrimary(sessionId: sessionId, frameId: frameId)
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Side-channel "primary" marker — write an empty `.primary` flag next to the HEIC
    /// so PhotoStore stays format-agnostic. Frame model will carry the flag once SwiftData
    /// integration lands.
    private func markPrimary(sessionId: UUID, frameId: UUID) async throws -> URL {
        let fileManager = FileManager.default
        let appSupport = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let dir = appSupport
            .appending(path: "zzbooth/photos/\(sessionId.uuidString)", directoryHint: .isDirectory)
        let heic = dir.appending(path: "\(frameId.uuidString).heic")
        let flag = dir.appending(path: "\(frameId.uuidString).primary")
        try Data().write(to: flag)
        return heic
    }

    private func generateThumbnails() async {
        var snapshot: CIImage?
        for _ in 0..<60 {
            try? await Task.sleep(for: .milliseconds(33))
            if let img = engine.latestPreviewImage() {
                snapshot = img
                break
            }
        }
        guard let snapshot else { return }

        let downscale = CGAffineTransform(scaleX: 0.18, y: 0.18)
        let small = snapshot.transformed(by: downscale)

        var dict: [String: NSImage] = [:]
        for preset in FilterPipeline.presets {
            let output = pipeline.apply(filterId: preset.id, to: small)
            if let image = nsImage(from: output) {
                dict[preset.id] = image
            }
        }
        thumbnails = dict
    }

    private func nsImage(from ciImage: CIImage) -> NSImage? {
        let context = SharedMetalContext.captureContext
        guard let cg = context.createCGImage(ciImage, from: ciImage.extent) else {
            return nil
        }
        let size = NSSize(width: ciImage.extent.width, height: ciImage.extent.height)
        return NSImage(cgImage: cg, size: size)
    }
}

private struct TimeoutError: Error {}

private func withTimeout<T: Sendable>(
    seconds: Double,
    operation: @escaping @Sendable () async throws -> T
) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await operation() }
        group.addTask {
            try await Task.sleep(for: .seconds(seconds))
            throw TimeoutError()
        }
        guard let value = try await group.next() else {
            throw TimeoutError()
        }
        group.cancelAll()
        return value
    }
}
