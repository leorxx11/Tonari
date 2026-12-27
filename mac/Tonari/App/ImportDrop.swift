import AppKit
import SwiftUI
import TonariCore
import UniformTypeIdentifiers

/// Folders dropped on the left half come in as DLsite works, on the right
/// as FANZA ones; video files go to the video library wherever they land.
///
/// An AppKit view over the whole window, since `onDrop` never hears of a drag
/// above the closed inspector's column.
struct ImportDrop: NSViewRepresentable {
    let isBusy: Bool
    @Binding var target: ImportKind?
    let add: ([URL], ImportKind) -> Void

    func makeNSView(context: Context) -> DropView { DropView() }

    func updateNSView(_ view: DropView, context: Context) { view.drop = self }

    final class DropView: NSView {
        var drop: ImportDrop?

        init() {
            super.init(frame: .zero)
            registerForDraggedTypes([.fileURL])
        }

        required init?(coder: NSCoder) { fatalError() }

        /// Clicks go to what is below; drags don't ask.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

        override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
            let kind = drop!.isBusy ? nil : kind(of: sender)
            drop!.target = kind
            return kind == nil ? [] : .copy
        }

        override func draggingExited(_ sender: NSDraggingInfo?) { drop!.target = nil }

        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            let kind = kind(of: sender)!
            drop!.target = nil
            drop!.add(kind == .videos ? videos(in: sender) : folders(in: sender), kind)
            return true
        }

        private func kind(of drag: NSDraggingInfo) -> ImportKind? {
            if !folders(in: drag).isEmpty {
                return .works(convert(drag.draggingLocation, from: nil).x < bounds.midX ? .dlsite : .fanza)
            }
            return videos(in: drag).isEmpty ? nil : .videos
        }

        private func files(in drag: NSDraggingInfo) -> [URL] {
            drag.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        }

        private func folders(in drag: NSDraggingInfo) -> [URL] { files(in: drag).filter(\.hasDirectoryPath) }

        private func videos(in drag: NSDraggingInfo) -> [URL] {
            files(in: drag).filter { file in
                UTType(filenameExtension: file.pathExtension).map { type in LocalVideoImport.contentTypes.contains { type.conforms(to: $0) } } ?? false
            }
        }
    }
}

struct DropHint: View {
    let target: ImportKind

    var body: some View {
        HStack(spacing: 12) {
            switch target {
            case .works(let catalog):
                ForEach(Catalog.allCases, id: \.self) { zone("\($0.label) 作品", $0.systemImage, active: $0 == catalog) }
            case .videos: zone("视频库", "film", active: true)
            }
        }
        .padding(12)
        .allowsHitTesting(false)
    }

    private func zone(_ title: String, _ symbol: String, active: Bool) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 40))
            Text(title).font(.title3.weight(.semibold))
        }
        .foregroundStyle(active ? AnyShapeStyle(Color.seal) : AnyShapeStyle(.secondary))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background.opacity(0.9), in: .rect(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(active ? AnyShapeStyle(Color.seal) : AnyShapeStyle(.quaternary), style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
        }
    }
}
