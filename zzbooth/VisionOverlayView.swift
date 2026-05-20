import SwiftUI
import zzboothCore

/// Translucent overlay drawing face bounding boxes + hand-gesture indicator + quality label.
/// Vision coords are normalized (0...1) with origin at bottom-left; we flip Y to match
/// SwiftUI's top-left origin.
struct VisionOverlayView: View {
    let faces: [FaceResult]
    let hands: [HandResult]
    let avgQuality: Float
    let gestureProgress: Double
    let activeGesture: HandGesture?

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topTrailing) {
                Canvas { context, size in
                    for face in faces {
                        let rect = mapToView(face.boundingBox, in: size)
                        let path = Path(roundedRect: rect, cornerRadius: 6)
                        context.stroke(path, with: .color(.green.opacity(0.7)), lineWidth: 2)
                    }
                }
                .allowsHitTesting(false)

                VStack(alignment: .trailing, spacing: 8) {
                    qualityBadge
                    if let activeGesture {
                        gestureIndicator(activeGesture, progress: gestureProgress)
                    }
                }
                .padding(.top, 16)
                .padding(.trailing, 16)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }

    private var qualityBadge: some View {
        let label: String
        let color: Color
        switch avgQuality {
        case 0.7...:
            label = "Tốt"
            color = .green
        case 0.4..<0.7:
            label = "OK"
            color = .yellow
        case 0.0001..<0.4:
            label = "Yếu"
            color = .orange
        default:
            label = "—"
            color = .secondary
        }
        return HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(label).font(.caption.weight(.medium))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.thinMaterial, in: .capsule)
    }

    private func gestureIndicator(_ gesture: HandGesture, progress: Double) -> some View {
        let symbol: String
        let text: String
        switch gesture {
        case .peaceSign:
            symbol = "hand.raised.fingers.spread"
            text = "Peace"
        case .thumbsUp:
            symbol = "hand.thumbsup"
            text = "Thumbs"
        case .heart:
            symbol = "heart.fill"
            text = "Heart"
        }
        return HStack(spacing: 8) {
            Image(systemName: symbol)
            Text(text).font(.caption.weight(.medium))
            ProgressView(value: progress)
                .progressViewStyle(.linear)
                .frame(width: 50)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.thinMaterial, in: .capsule)
    }

    /// Convert Vision-normalized rect (origin bottom-left, y goes up) to SwiftUI
    /// view rect (origin top-left, y goes down).
    private func mapToView(_ normalized: CGRect, in size: CGSize) -> CGRect {
        CGRect(
            x: normalized.minX * size.width,
            y: (1 - normalized.maxY) * size.height,
            width: normalized.width * size.width,
            height: normalized.height * size.height
        )
    }
}
