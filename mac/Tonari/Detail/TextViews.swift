import AppKit
import SwiftUI
import TonariCore

/// One run of description text between images, selectable across its headings
/// and paragraphs. A SwiftUI `Text` this long stalls the main thread.
struct DescriptionText: NSViewRepresentable {
    let blocks: [WorkDescription.Block]

    final class Coordinator {
        var blocks: [WorkDescription.Block] = []
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSTextView {
        // With TextKit 1, whose layout manager reports the height below.
        let view = NSTextView(usingTextLayoutManager: false)
        view.isEditable = false
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer!.lineFragmentPadding = 0
        return view
    }

    /// Setting the text drops the selection, so only when it changed.
    func updateNSView(_ view: NSTextView, context: Context) {
        guard context.coordinator.blocks != blocks else { return }
        context.coordinator.blocks = blocks
        view.textStorage!.setAttributedString(attributed)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let container = nsView.textContainer!
        let shown = container.size
        // Also asked about widths the view never takes, so the text goes back
        // to its own afterwards.
        defer { container.size = shown }
        container.size = CGSize(width: width, height: .greatestFiniteMagnitude)
        nsView.layoutManager!.ensureLayout(for: container)
        return CGSize(width: width, height: nsView.layoutManager!.usedRect(for: container).height.rounded(.up))
    }

    private var attributed: NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 7
        let out = NSMutableAttributedString()
        for (index, block) in blocks.enumerated() {
            let (text, font) = switch block {
            case .heading(let text): (text, NSFont.boldSystemFont(ofSize: 14))
            case .paragraph(let text): (text, NSFont.systemFont(ofSize: 14))
            }
            out.append(NSAttributedString(
                string: (index > 0 ? "\n\n" : "") + text,
                attributes: [.font: font, .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph]
            ))
        }
        return out
    }
}

/// A readme or script in full, laying out only what's on screen.
struct ReadOnlyTextView: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let view = scroll.documentView as! NSTextView
        view.isEditable = false
        view.drawsBackground = false
        view.font = .systemFont(ofSize: 14)
        view.textContainerInset = NSSize(width: 14, height: 14)
        view.string = text
        scroll.drawsBackground = false
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {}
}
