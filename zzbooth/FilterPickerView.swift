import SwiftUI
import zzboothCore

struct FilterPickerView: View {
    let presets: [FilterPreset]
    let thumbnails: [String: NSImage]
    @Binding var selectedId: String

    @Namespace private var glassNamespace

    var body: some View {
        GlassEffectContainer(spacing: 18) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(presets) { preset in
                        FilterChip(
                            preset: preset,
                            thumbnail: thumbnails[preset.id],
                            isSelected: selectedId == preset.id,
                            glassNamespace: glassNamespace
                        )
                        .onTapGesture {
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) {
                                selectedId = preset.id
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
        }
    }
}

private struct FilterChip: View {
    let preset: FilterPreset
    let thumbnail: NSImage?
    let isSelected: Bool
    let glassNamespace: Namespace.ID

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                if let thumbnail {
                    Image(nsImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                } else {
                    Rectangle().fill(.gray.opacity(0.25))
                }
            }
            .frame(width: 76, height: 76)
            .clipShape(.rect(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .stroke(isSelected ? Color.accentColor : Color.white.opacity(0.18),
                            lineWidth: isSelected ? 3 : 1)
            }
            .glassEffect(
                isSelected ? .regular.tint(.accentColor).interactive() : .regular.interactive(),
                in: .rect(cornerRadius: 14)
            )
            .glassEffectID(preset.id, in: glassNamespace)

            Text(preset.displayName)
                .font(.caption)
                .lineLimit(1)
                .foregroundStyle(isSelected ? .primary : .secondary)
        }
        .frame(width: 92)
    }
}
