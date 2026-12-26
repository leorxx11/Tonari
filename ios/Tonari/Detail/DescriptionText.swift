import SwiftUI
import TonariCore

/// One run of description text between images, selectable across its headings
/// and paragraphs. A SwiftUI `Text` this long stalls the main thread.
struct DescriptionText: UIViewRepresentable {
    let blocks: [WorkDescription.Block]

    final class Coordinator {
        var blocks: [WorkDescription.Block] = []
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.adjustsFontForContentSizeCategory = true
        return view
    }

    /// Setting the text drops the selection, so only when it changed.
    func updateUIView(_ view: UITextView, context: Context) {
        guard context.coordinator.blocks != blocks else { return }
        context.coordinator.blocks = blocks
        view.attributedText = attributed
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite else { return nil }
        return CGSize(width: width, height: uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
    }

    private var attributed: NSAttributedString {
        let body = UIFont.preferredFont(forTextStyle: .subheadline)
        let bold = UIFont(descriptor: body.fontDescriptor.withSymbolicTraits(.traitBold)!, size: 0)
        let out = NSMutableAttributedString()
        for (index, block) in blocks.enumerated() {
            let (text, font) = switch block {
            case .heading(let text): (text, bold)
            case .paragraph(let text): (text, body)
            }
            out.append(NSAttributedString(
                string: (index > 0 ? "\n\n" : "") + text,
                attributes: [.font: font, .foregroundColor: UIColor.label]
            ))
        }
        return out
    }
}
