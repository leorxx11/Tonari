import SwiftUI
import TonariCore

/// Every tag in the library, the ones listened to lately first. Pick one to
/// see its works, or several to let chance choose among the works carrying
/// all of them.
struct TagPickerSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appDatabase) private var database
    @Environment(\.dismiss) private var dismiss
    @State private var tags: [HomeQueries.Tag] = []
    @State private var selected: Set<String> = []

    var body: some View {
        VStack(spacing: 0) {
            Text("按标签挑").font(.headline).padding(.vertical, 14)
            Divider()
            ScrollView {
                FlowLayout(spacing: 7, lineSpacing: 7) {
                    ForEach(tags, id: \.name, content: chip)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
            Divider()
            HStack {
                Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("查看作品") {
                    dismiss()
                    model.push(.chip(WorkChip(.genre, selected.first!)))
                }
                .disabled(selected.count != 1)
                Button("随机一部") {
                    dismiss()
                    model.openRandomWork(in: nil, tagged: selected, database: database)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(selected.isEmpty)
            }
            .padding(14)
        }
        .frame(width: 520, height: 420)
        .task { tags = try! await database.reader.read { try HomeQueries.tags($0) } }
    }

    private func chip(_ tag: HomeQueries.Tag) -> some View {
        let on = selected.contains(tag.name)
        return Button {
            if on { selected.remove(tag.name) } else { selected.insert(tag.name) }
        } label: {
            HStack(spacing: 4) {
                Text(tag.name)
                Text("\(tag.count)").opacity(0.6)
            }
        }
        .buttonStyle(ChipButtonStyle(on: on))
    }
}
