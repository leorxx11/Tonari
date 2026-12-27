import SwiftUI
import TonariCore

/// The cover and samples in one frame: swipe on a trackpad, or the arrows
/// that show under the pointer. Clicking fills the window with the picture.
struct CoverPager: View {
    let images: [String]
    let seed: String
    var ratio: CGFloat = 4 / 3
    /// How a picture of another shape sits in the frame.
    var contentMode = ContentMode.fit
    @Binding var index: Int?

    @Environment(MainWindow.self) private var window
    @State private var hovering = false

    var body: some View {
        let current = index ?? 0
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(Array(images.enumerated()), id: \.offset) { offset, path in
                    LocalImage(path: path, contentMode: contentMode)
                        .containerRelativeFrame([.horizontal, .vertical])
                        .contentShape(.rect)
                        .onTapGesture {
                            window.gallery = GallerySelection(images: images.map(GalleryImage.local), index: offset) { index = $0 }
                        }
                        .id(offset)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $index)
        .scrollIndicators(.never)
        .aspectRatio(ratio, contentMode: .fit)
        .background {
            if images.isEmpty { CoverPlaceholder(seed: seed) } else { Color.imageBackground }
        }
        .overlay(alignment: .bottom) {
            if images.count > 1 {
                HStack(spacing: 5) {
                    ForEach(images.indices, id: \.self) { Circle().fill(.white.opacity($0 == current ? 1 : 0.45)).frame(width: 6, height: 6) }
                }
                .shadow(color: .black.opacity(0.4), radius: 2)
                .padding(.bottom, 8)
            }
        }
        .overlay {
            if hovering && images.count > 1 {
                HStack {
                    if current > 0 { arrow("上一张", "chevron.left", to: current - 1) }
                    Spacer()
                    if current < images.count - 1 { arrow("下一张", "chevron.right", to: current + 1) }
                }
                .padding(7)
            }
        }
        .clipShape(.rect(cornerRadius: 10))
        .onHover { hovering = $0 }
    }

    private func arrow(_ title: String, _ symbol: String, to target: Int) -> some View {
        Button { withAnimation { index = target } } label: {
            Image(systemName: symbol)
                .font(.callout.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(.black.opacity(0.42), in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}
