import SwiftUI
import MetalKit
import CoreImage
import zzboothCore

struct MetalCameraPreviewView: NSViewRepresentable {
    let frames: AsyncStream<CIImage>
    let pipeline: FilterPipeline?

    func makeCoordinator() -> Coordinator {
        Coordinator(frames: frames, pipeline: pipeline)
    }

    func makeNSView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: SharedMetalContext.device)
        view.framebufferOnly = false
        view.colorPixelFormat = .bgra8Unorm
        view.preferredFramesPerSecond = 30
        view.enableSetNeedsDisplay = false
        view.isPaused = false
        view.autoResizeDrawable = true
        view.delegate = context.coordinator
        return view
    }

    func updateNSView(_ nsView: MTKView, context: Context) {
        context.coordinator.update(pipeline: pipeline)
    }

    static func dismantleNSView(_ nsView: MTKView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class Coordinator: NSObject, MTKViewDelegate {
        private let ciContext = SharedMetalContext.previewContext
        private let commandQueue: MTLCommandQueue?
        private var latestImage: CIImage?
        private var pipeline: FilterPipeline?
        private var streamTask: Task<Void, Never>?

        init(frames: AsyncStream<CIImage>, pipeline: FilterPipeline?) {
            self.commandQueue = SharedMetalContext.device?.makeCommandQueue()
            self.pipeline = pipeline
            super.init()
            streamTask = Task { [weak self] in
                for await image in frames {
                    self?.latestImage = image
                }
            }
        }

        func update(pipeline: FilterPipeline?) {
            self.pipeline = pipeline
        }

        func detach() {
            streamTask?.cancel()
            streamTask = nil
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            guard let source = latestImage,
                  let drawable = view.currentDrawable,
                  let commandBuffer = commandQueue?.makeCommandBuffer() else {
                return
            }

            let filtered: CIImage
            if let pipeline {
                filtered = pipeline.apply(to: source)
            } else {
                filtered = source
            }

            let drawableSize = view.drawableSize
            let extent = filtered.extent
            guard extent.width > 0, extent.height > 0 else { return }

            let scale = min(drawableSize.width / extent.width, drawableSize.height / extent.height)
            let scaledWidth = extent.width * scale
            let scaledHeight = extent.height * scale
            let tx = (drawableSize.width - scaledWidth) / 2 - extent.origin.x * scale
            let ty = (drawableSize.height - scaledHeight) / 2 - extent.origin.y * scale

            let transformed = filtered
                .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                .transformed(by: CGAffineTransform(translationX: tx, y: ty))

            let destination = CIRenderDestination(
                width: Int(drawableSize.width),
                height: Int(drawableSize.height),
                pixelFormat: view.colorPixelFormat,
                commandBuffer: commandBuffer,
                mtlTextureProvider: { drawable.texture }
            )

            do {
                _ = try ciContext.startTask(toRender: transformed, to: destination)
            } catch {
                return
            }

            commandBuffer.present(drawable)
            commandBuffer.commit()
        }

        deinit {
            streamTask?.cancel()
        }
    }
}
