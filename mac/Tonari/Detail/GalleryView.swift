import SwiftUI
import TonariCore

enum GalleryImage: Hashable {
    case local(String)
    case remote(URL)
    /// A picture bundled with a work.
    case file(PreviewFile)
}

struct GallerySelection {
    let images: [GalleryImage]
    let index: Int
    /// Keeps the page underneath on the same image.
    var follow: ((Int) -> Void)?
}

/// Pictures filling the window: ← → step through them, Esc or a click
/// outside closes.
struct GalleryView: View {
    let selection: GallerySelection
    let close: () -> Void

    @State private var index: Int

    init(selection: GallerySelection, close: @escaping () -> Void) {
        self.selection = selection
        self.close = close
        _index = State(initialValue: selection.index)
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.94)
                .contentShape(.rect)
                .onTapGesture(perform: close)
            GalleryPicture(image: selection.images[index])
                .id(index)
                .padding(.horizontal, 100)
                .padding(.vertical, 48)
            HStack {
                OverlayButton(title: "上一张", symbol: "chevron.left", size: 40) { step(-1) }
                    .keyboardShortcut(.leftArrow, modifiers: [])
                    .opacity(index > 0 ? 1 : 0)
                    .disabled(index == 0)
                Spacer()
                OverlayButton(title: "下一张", symbol: "chevron.right", size: 40) { step(1) }
                    .keyboardShortcut(.rightArrow, modifiers: [])
                    .opacity(index < selection.images.count - 1 ? 1 : 0)
                    .disabled(index == selection.images.count - 1)
            }
            .padding(.horizontal, 36)
        }
        .overlay(alignment: .topTrailing) {
            OverlayButton(title: "关闭", symbol: "xmark", size: 30, action: close)
                .keyboardShortcut(.cancelAction)
                .padding(14)
        }
        .overlay(alignment: .bottom) {
            Text("\(index + 1) / \(selection.images.count)")
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.65))
                .padding(.bottom, 16)
        }
        .ignoresSafeArea()
    }

    private func step(_ delta: Int) {
        index += delta
        selection.follow?(index)
    }
}

/// A round button over what fills the window.
struct OverlayButton: View {
    let title: String
    let symbol: String
    let size: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(.white.opacity(0.14), in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

private struct GalleryPicture: View {
    let image: GalleryImage

    @Environment(\.appDatabase) private var database
    @State private var picture: NSImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let picture {
                Image(nsImage: picture).resizable().scaledToFit().clipShape(.rect(cornerRadius: 6))
            } else if failed {
                Label("图片加载失败", systemImage: "exclamationmark.triangle").foregroundStyle(.white)
            } else {
                Color.clear
            }
        }
        .task {
            picture = await load()
            failed = picture == nil
        }
    }

    private func load() async -> NSImage? {
        switch image {
        case .local(let path):
            return NSImage(contentsOf: .appData.appending(path: path))
        case .remote(let url):
            return await RemoteImages.image(url)
        case .file(let file):
            do {
                return NSImage(data: try await file.data(database))
            } catch {
                DiagnosticLog.shared.write("files", "image_load_failed", ["file": file.name, "error": "\(error)"])
                return nil
            }
        }
    }
}
