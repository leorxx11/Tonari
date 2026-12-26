import SwiftUI

/// A list row that does something: its title in seal red, a count or time at
/// its end.
struct ActionRow: View {
    private let title: String
    private let value: String?
    private let action: () -> Void

    init(_ title: String, value: String? = nil, action: @escaping () -> Void) {
        self.title = title
        self.value = value
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                if let value {
                    Text(value).foregroundStyle(.secondary)
                }
            }
        }
        .tint(Color.seal)
    }
}

/// Work under way: how far along, with a thin bar.
struct ProgressRow: View {
    private let title: String
    private let done: Int
    private let total: Int

    init(_ title: String, done: Int, total: Int) {
        self.title = title
        self.done = done
        self.total = total
    }

    var body: some View {
        VStack(spacing: 10) {
            LabeledContent(title) {
                Text("\(done) / \(total)").monospacedDigit()
            }
            ProgressView(value: Double(done), total: Double(max(total, 1)))
                .tint(Color(.systemGray))
        }
        .padding(.vertical, 2)
    }
}
